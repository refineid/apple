// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Operations a document profile supports, independent of current readiness.
public struct DocumentCapabilities: Equatable, Sendable {
  /// Which local credential class opens the contactless application.
  public enum UnsealCredentialKind: Equatable, Sendable {
    /// The operation's PIN or PUK. Never try a stored personal CAN here.
    case organizationCredential
    /// The printed personal card or passport access number.
    case personalCan
  }

  /// Whether this profile supports authentication.
  public let canAuthenticate: Bool

  /// Whether this profile supports document signing.
  public let canSignDocuments: Bool

  /// Whether a local reader can offer PIN management.
  public let canManagePins: Bool

  /// Whether this profile has a CAN-accessible travel application.
  public let supportsCanTravelDocument: Bool

  /// A missing classification permits no automatic unseal.
  public let unsealCredential: UnsealCredentialKind?

  internal init(kind: DocumentKind) {
    let hasEid = kind.references != nil
    canAuthenticate = hasEid || kind == .remoteAuthentication
    canSignDocuments = hasEid
    canManagePins = hasEid
    switch kind {
    case .finnishCitizenV31, .finnishCitizenV40, .finnishPassport:
      supportsCanTravelDocument = true
      unsealCredential = .personalCan

    case .estonianId2018, .estonianId2025:
      supportsCanTravelDocument = false
      unsealCredential = .personalCan

    case .finnishOrganizationV50:
      supportsCanTravelDocument = false
      unsealCredential = .organizationCredential

    case .unrecognized, .remoteAuthentication:
      supportsCanTravelDocument = false
      unsealCredential = nil
    }
  }
}
