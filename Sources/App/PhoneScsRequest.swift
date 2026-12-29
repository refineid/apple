// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// The local reader, exact leaves and independently validated SCS operation.
  internal struct PhoneScsRequest: Sendable {
    internal struct Selection: Sendable {
      internal let lifetime: PhonePersistentTokenRelay.SigningLifetime
      internal let authentication: CertBundle
      internal let signing: PhonePersistentTokenRelay.SigningOffer?
      internal let registration: DocumentRegistry.AntennaRegistration?

      internal var leaf: Data { signing?.der ?? authentication.leafDER }

      /// The card thread repeats this check before every credential command.
      internal var isLive: Bool {
        let now = Date()
        return lifetime.isActive && authentication.isCurrent(at: now)
          && registration?.isCurrent != false && signing?.stillSelected != false
          && (signing?.expires ?? authentication.validity.upperBound) >= now
      }

      @MainActor internal var isSelected: Bool {
        let relay = PhonePersistentTokenRelay.shared
        let route = RappCardRoute.current
        guard route.isCurrent, relay.signingLifetime === lifetime,
          DocumentRegistry.shared.servedDocument(on: route)?.certificates.auth == authentication,
          signing.map(relay.accepts) != false
        else { return false }
        return isLive
      }

      /// NFC organization cards would require a PIN before the live leaf check.
      @MainActor
      internal static func resolve(
        binding: RappScsBinding,
        lifetime: PhonePersistentTokenRelay.SigningLifetime,
        qualified: PhonePersistentTokenRelay.SigningOffer?
      ) -> Self? {
        let registry = DocumentRegistry.shared
        let route = RappCardRoute.current
        let antenna = registry.antennaRegistration(on: route)
        guard let auth = registry.servedDocument(on: route)?.certificates.auth,
          RappCertificateFingerprint(certificate: auth.leafDER)
            == binding.authenticationFingerprint,
          route.usesReader || antenna?.registration.certificate == auth.leafDER
        else { return nil }
        let selected: PhonePersistentTokenRelay.SigningOffer?
        switch binding.kind {
        case .authentication:
          guard binding.authenticationFingerprint == binding.certificateFingerprint else {
            return nil
          }
          selected = nil
        case .signature:
          guard let qualified, qualified.authentication == binding.authenticationFingerprint,
            qualified.signing == binding.certificateFingerprint, qualified.der != auth.leafDER
          else { return nil }
          selected = qualified
        }
        let local = Self(
          lifetime: lifetime, authentication: auth, signing: selected, registration: antenna)
        return local.isSelected ? local : nil
      }
    }

    internal let identifier: RappOperationIdentifier
    internal let operation: RappOperationDriver.Operation
    internal let selection: Selection
    internal let authorization: ScsCustodian.Authorization
    internal let action: RappAuthorizationRequest.Action
    internal let token: WebEidCancellation

    internal var isLive: Bool {
      !token.isCancelled && !authorization.isExpired && selection.isLive
    }

    internal init?(
      identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      selection: Selection,
      authorization: ScsCustodian.Authorization,
      token: WebEidCancellation
    ) {
      guard let form = operation.scs?.form, authorization.epoch == selection.lifetime.identifier,
        authorization.leaf == selection.leaf,
        let hash = WebEidHashFunction.allCases.first(where: { $0.signingHash == authorization.hash }
        )
      else { return nil }
      let step: ScsApprovalDetails.Action
      switch form {
      case .challenge, .executeChallenge:
        step = .challenge
      case .document, .executeDocument:
        step = .document
      case .executeCMS:
        step = .cms
      case .begin:
        step = .handshake(authorization.purpose)
      }
      let details = ScsApprovalDetails(
        action: step, origin: authorization.origin,
        certificate: ScsConsentDetails.sha256Hex(of: authorization.leaf),
        algorithm: hash.rawValue,
        digest: authorization.consentDigest.map { String(format: "%02x", $0) }.joined())
      guard details.purpose == authorization.purpose else { return nil }
      self.identifier = identifier
      self.operation = operation
      self.selection = selection
      self.authorization = authorization
      action = .scs(details)
      self.token = token
    }

    /// SCS has no way to acquire an authentication hold or a batch entry.
    internal static func freshPin(
      for purpose: ScsSignPurpose, decision: RappAuthorizationDecision
    ) -> RappCardExecutor.SigningPin? {
      switch (purpose, decision) {
      case (.authentication, .approvedScsAuthentication(let entry)):
        .enteredPin1(entry)
      case (.qualified, .approvedScsSignature(let entry)):
        .pin2(entry)
      default:
        nil
      }
    }
  }
#endif
