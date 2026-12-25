// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The document profile, independent of the interface used to reach it.
public enum DocumentKind: CaseIterable, Hashable, Sendable {
  /// EstEID 2018 and 2018 v2.
  case estonianId2018
  /// EstEID 2025.
  case estonianId2025
  /// FINEID S4-1 v3.1.
  case finnishCitizenV31
  /// FINEID S4-1 v4.0.
  case finnishCitizenV40
  /// FINEID S1 v5.0 organization card.
  case finnishOrganizationV50
  /// Finnish travel document without an eID application.
  case finnishPassport
  /// A paired phone offers authentication without naming the physical model.
  case remoteAuthentication
  /// Presence alone establishes no capabilities.
  case unrecognized

  /// Protocol capabilities before any source-specific checks.
  public var capabilities: DocumentCapabilities { DocumentCapabilities(kind: self) }

  /// Credential numbering for a recognized eID application.
  internal var references: CredentialReferenceSet? {
    switch self {
    case .estonianId2018:
      .estonian2018
    case .estonianId2025:
      .estonian2025
    case .finnishCitizenV31, .finnishCitizenV40:
      .citizen
    case .finnishOrganizationV50:
      .organization
    case .finnishPassport, .unrecognized, .remoteAuthentication:
      nil
    }
  }

  /// Maps the Finnish model recognized by a reader.
  ///
  /// Estonian profiles require independent identification of the eID application.
  public init(model: FineidCardModel?) {
    switch model {
    case .finnishPassport:
      self = .finnishPassport
    case .gemaltoMultiAppV42:
      self = .finnishCitizenV31
    case .idemiaCosmoX:
      self = .finnishOrganizationV50
    case .thalesMultiAppV50:
      self = .finnishCitizenV40
    case nil:
      self = .unrecognized
    }
  }
}
