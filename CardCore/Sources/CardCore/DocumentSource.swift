// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A reader's immutable report with no session, credentials or retry counts.
public struct DocumentSource: Equatable, Sendable {
  /// The reader that must resolve the live insertion or offer.
  public enum Reader: Hashable, Sendable {
    /// A locally attached reader.
    case local(LocalReaderID)
    /// A paired phone acting as custodian.
    case remote(RemoteReaderID)
  }

  /// Operations the custodian currently offers under the negotiated profiles.
  public enum RemoteAvailability: Equatable, Sendable {
    /// The phone confirmed the authentication leaf for this document.
    case confirmedAuthentication
    /// An existing offer remains visible during RAPP departure grace.
    case retained
  }

  /// The only maintenance path a local document can offer.
  public enum Maintenance: Equatable, Sendable {
    /// Complete a confirmed pending activation.
    case activate
    /// Change or recover a PIN subject to the live credential checks.
    case managePins
  }

  /// The maintenance operation available before collecting credentials.
  public let maintenance: Maintenance?

  /// A local signing request may start before its qualified leaf is read.
  ///
  /// This never supplies a certificate or authorizes a card command.
  public let canRequestLocalSignature: Bool

  /// The identity of the reporting reader.
  public let reader: Reader

  /// The identified document profile.
  public let kind: DocumentKind

  /// Setup state on this source.
  public let lifecycle: DocumentLifecycle

  /// The leaves available to the catalog once setup is complete.
  public let certificates: DocumentCertificates?

  /// The operations available on this source alone.
  public let readiness: DocumentReadiness

  /// Projects local management details into operation availability.
  ///
  /// Supply the activation preflight for the pending step. A ready
  /// lifecycle alone cannot establish that the credential is usable.
  public init?(
    local reader: LocalReaderID,
    kind: DocumentKind,
    lifecycle: DocumentLifecycle,
    certificates: DocumentCertificates?,
    pinStatus: PinStatus?,
    activation: ActivationReadiness,
    at date: Date
  ) {
    let capabilities = kind.capabilities
    guard kind != .remoteAuthentication else { return nil }
    guard certificates == nil || kind.references != nil else { return nil }
    switch lifecycle {
    case .awaitingActivation:
      guard kind.references == .citizen || kind.references == .organization else { return nil }

    case .awaitingCan:
      guard capabilities.unsealCredential == .personalCan else { return nil }

    case .awaitingCardSlot:
      guard capabilities.unsealCredential == .organizationCredential else { return nil }

    case .ready, .unresolved:
      break
    }
    self.reader = .local(reader)
    self.kind = kind
    self.lifecycle = lifecycle
    let activated = kind.references?.isEstonian == true || activation == .alreadyActivated
    let ready = lifecycle == .ready && activated
    self.certificates = ready ? certificates : nil
    let signing = certificates?.signing ?? []
    canRequestLocalSignature =
      ready && capabilities.canSignDocuments
      && pinStatus?.permits(.qualifiedSignature, on: kind) == true
      && (signing.isEmpty || signing.contains { $0.isCurrent(at: date) })
    if lifecycle == .awaitingActivation, activation == .ready {
      maintenance = .activate
      readiness = .activation
    } else {
      maintenance = ready && capabilities.canManagePins ? .managePins : nil
      readiness = DocumentReadiness(
        local: self.certificates, kind: kind, status: pinStatus, at: date)
    }
  }

  /// Projects an existing RAPP identity offer without local credential inputs.
  public init?(
    remote reader: RemoteReaderID,
    kind: DocumentKind,
    certificates: DocumentCertificates,
    availability: RemoteAvailability,
    at date: Date
  ) {
    guard kind.capabilities.canAuthenticate, certificates.auth != nil,
      kind.capabilities.canSignDocuments || certificates.signing.isEmpty
    else { return nil }
    self.reader = .remote(reader)
    canRequestLocalSignature = false
    maintenance = nil
    self.kind = kind
    lifecycle = .ready
    self.certificates = certificates
    switch availability {
    case .confirmedAuthentication:
      readiness = DocumentReadiness(confirmedAuthentication: certificates, at: date)

    case .retained:
      readiness = .unavailable
    }
  }
}
