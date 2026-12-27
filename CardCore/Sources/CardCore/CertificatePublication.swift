// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Whether a live card can offer a certificate to an external consumer.
public enum CertificatePublication: Equatable, Sendable {
  /// Keep the card in setup with no certificate or private key items.
  case activationRequired(ActivationClassification, CardActivationNeeds)

  /// The requested credential is usable on this insertion.
  case ready

  /// Insufficient evidence or an unusable key. Never infer factory state.
  case unavailable
}

extension CardOperations {
  /// The live observation for one document.
  ///
  /// A transport error must leave the registered signing capability intact.
  public enum QualifiedDiscovery: Equatable, Sendable {
    case differentCard
    case restricted
    case initialPin2
    case certificate(Data)
  }

  /// Both FINEID PINs have positive activation evidence in this session.
  public var activationConfirmed: Bool { referenceMemo.activatedNumbering != nil }

  /// Evidence permitting a PIN-free signing file check for an activated card.
  ///
  /// The signing certificate still needs validation. An unknown first-use
  /// flag never permits discovery. A blocked PIN overrides a change request.
  public func signingReadiness() throws -> PrimedIdentity.SigningCheck {
    guard let numbering = resolvedNumbering else { return .unavailable }
    if numbering.isEstonian {
      guard PinStatus.isUsable(try probeRetryCounter(role: .pin2), numbering: numbering)
      else { return .unavailable }
      if numbering == .estonian2025 {
        switch try readPinChangeRecord(role: .pin2) {
        case .unchanged:
          return .initialPin2
        case .unreadable:
          return .unavailable
        case .changed:
          break
        }
      }
      return .onDemand
    }
    guard referenceMemo.activatedNumbering == numbering,
      let probe = probedRetryCounter(role: .pin2),
      PinStatus.isUsable(probe, numbering: numbering)
    else { return .unavailable }
    return .onDemand
  }

  /// Rereading a leaf on one uninterrupted secure channel adds no evidence.
  ///
  /// Only the bytes belong here. Check publication and PIN policy separately.
  /// A plain reader or a new channel always starts with a live read.
  public func sessionCertificate(_ slot: CertificateSlot) throws -> Data {
    guard let secure = channel as? SecureMessagingChannel, channelPin == nil else {
      return try readCertificate(slot)
    }
    guard !secure.failed else { throw SecureMessagingChannel.Failure.desynchronized }
    if let leaf = referenceMemo.certificates[slot] { return leaf }
    let leaf = try readCertificate(slot)
    referenceMemo.certificates[slot] = leaf
    return leaf
  }

  /// Checks the live insertion without transmitting any credentials.
  ///
  /// The caller supplies the authentication leaf it just read. A signing
  /// leaf cannot date the citizen activation scheme, so signing discovery
  /// reads the authentication leaf from this same session when needed.
  public func certificatePublication(
    for key: CardSigningKey,
    authenticationCertificate: Data?
  ) throws -> CertificatePublication {
    referenceMemo.checkedPublication = true
    referenceMemo.activatedNumbering = nil
    let numbering = try resolveCredentialReferences()
    if numbering.isEstonian {
      return try estonianPublication(for: key, numbering: numbering)
    }
    let leaf: Data?
    if numbering == .citizen, authenticationCertificate == nil {
      leaf = try sessionCertificate(.authentication)
    } else {
      leaf = authenticationCertificate
    }
    guard
      let activation = ActivationClassification.decide(
        numbering: numbering, authenticationCertificateDER: leaf)
    else { return .unavailable }

    let first = try publicationState(for: .pin1, scheme: activation.scheme)
    guard first != .undecided else { return .unavailable }
    let second = try publicationState(for: .pin2, scheme: activation.scheme)
    guard second != .undecided else { return .unavailable }
    let needs = CardActivationNeeds(pin1: first == .ready, pin2: second == .ready)
    if needs.any { return .activationRequired(activation, needs) }
    referenceMemo.activatedNumbering = numbering
    let role: CredentialRole = key == .authentication ? .pin1 : .pin2
    return try publicationForCredential(role, numbering: numbering)
  }

  /// A certificate read is distinct from an offer to a browser or requester.
  public func canPublishCertificate(_ key: CardSigningKey, leaf: Data) -> Bool {
    let authentication = key == .authentication ? leaf : nil
    return (try? certificatePublication(for: key, authenticationCertificate: authentication))
      == .ready
  }

  /// Adds an optional signing leaf to an authentication identity that just
  /// passed publication on this insertion.
  ///
  /// FINEID activation checked both flags and left the PIN 2 probe
  /// in the session. EstEID authentication
  /// says nothing about first-use signing restrictions, so check those here.
  public func readSigningCertificateForActivatedCard() -> Data? {
    guard (try? signingReadiness()) == .onDemand else { return nil }
    return (try? readCertificate(.qualifiedSignature))
      ?? (try? readCertificate(.secondQualifiedSignature))
  }

  internal func publicationState(
    for role: CredentialRole,
    scheme: ActivationScheme
  ) throws -> ActivationReadiness {
    let probe = try probeRetryCounter(role: role)
    if case .other = probe { return .undecided }
    let record: PinChangeRecord
    do {
      record = try checkedChangeRecord(role: role)
    } catch is ActivationGateError {
      return .undecided
    }
    if record == .unreadable {
      if probe == .noInformation { return .undecided }
      if case .remaining(let count) = probe,
        count.attemptsRemaining > RetryCount.pristineAllowance
      {
        return .undecided
      }
    }
    return ActivationPreflight.evaluate(scheme: scheme, probe: probe, changeRecord: record)
  }

  private func estonianPublication(
    for key: CardSigningKey,
    numbering: CredentialReferenceSet
  ) throws -> CertificatePublication {
    if key == .qualifiedSignature, numbering == .estonian2025,
      try readPinChangeRecord(role: .pin2) != .changed
    {
      return .unavailable
    }
    let role: CredentialRole = key == .authentication ? .pin1 : .pin2
    return try publicationForCredential(role, numbering: numbering)
  }

  private func publicationForCredential(
    _ role: CredentialRole,
    numbering: CredentialReferenceSet
  ) throws -> CertificatePublication {
    let probe = try probeRetryCounter(role: role)
    return PinStatus.isUsable(probe, numbering: numbering) ? .ready : .unavailable
  }

  /// A deferred read never presents a credential.
  ///
  /// Verify the exact authentication leaf before inspecting the signing key.
  public func discoverSigningCertificate(
    authentication: Data, numbering: CredentialReferenceSet
  ) throws -> QualifiedDiscovery {
    guard numbering != .organization,
      try sessionCertificate(.authentication) == authentication,
      try resolveCredentialReferences() == numbering
    else { return .differentCard }
    guard
      try certificatePublication(
        for: .authentication, authenticationCertificate: authentication
      ) == .ready
    else { return .restricted }
    switch try signingReadiness() {
    case .onDemand:
      break
    case .initialPin2:
      return .initialPin2
    case .eligible, .unavailable:
      return .restricted
    }
    do {
      let leaf = try firstSigningLeaf()
      return leaf == authentication ? .restricted : .certificate(leaf)
    } catch CardOperationError.selectRejected(.fileNotFound) {
      return .restricted
    } catch CardOperationError.readFailed(let failure) {
      switch failure {
      case .emptyFile, .objectTooLarge, .oversizedChunk, .truncatedObject:
        return .restricted
      case .unexpectedStatus:
        throw CardOperationError.readFailed(failure)
      }
    }
  }

  private func firstSigningLeaf() throws -> Data {
    do {
      return try sessionCertificate(.qualifiedSignature)
    } catch CardOperationError.selectRejected(.fileNotFound) {
      return try sessionCertificate(.secondQualifiedSignature)
    }
  }
}
