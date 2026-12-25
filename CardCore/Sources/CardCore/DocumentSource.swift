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
    /// The phone confirmed this document and these operations.
    case confirmed(authentication: Bool, signing: Bool)
    /// An existing offer remains visible during RAPP departure grace.
    case retained
  }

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
    readiness = DocumentReadiness(
      certificates: self.certificates,
      at: date,
      authentication: ready && capabilities.canAuthenticate
        && pinStatus?.permits(.authentication, on: kind) == true,
      signing: ready && capabilities.canSignDocuments
        && pinStatus?.permits(.qualifiedSignature, on: kind) == true,
      activation: lifecycle == .awaitingActivation && activation == .ready)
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
    self.kind = kind
    lifecycle = .ready
    self.certificates = certificates
    let authenticate: Bool
    let sign: Bool
    switch availability {
    case .confirmed(let authentication, let signing):
      authenticate = authentication
      sign = signing

    case .retained:
      authenticate = false
      sign = false
    }
    readiness = DocumentReadiness(
      certificates: certificates,
      at: date,
      authentication: kind.capabilities.canAuthenticate && authenticate,
      signing: kind.capabilities.canSignDocuments && sign,
      activation: false)
  }
}
