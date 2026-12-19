// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Card profile presets for the five-document hardware validation matrix.
public enum HarnessCardProfile: String, CaseIterable, Equatable, Sendable {
  /// Estonian eID 2025 (Thales MultiApp / PKCS#15 + DF.DD, no eMRTD).
  case esteid2025 = "esteid-2025"

  /// Finnish biometric passport (ICAO Doc 9303 eMRTD, contactless only).
  case finnishPassport = "finnish-passport"

  /// FINEID Gemalto MultiApp v4.2 (S4-1 v3.1).
  case gemaltoS41V31 = "gemalto-s4-1-v3.1"

  /// FINEID Idemia Cosmo X organizational card (S1 v5.0).
  case idemiaCosmoX = "idemia-cosmo-x"

  /// FINEID Thales MultiApp v5.0 (S4-1 v4.0).
  case thalesS41V40 = "thales-s4-1-v4.0"

  /// Human-readable description of the card profile.
  public var displayName: String {
    switch self {
    case .esteid2025:
      "EstEID 2025"

    case .finnishPassport:
      "Finnish Passport (ICAO 9303)"

    case .gemaltoS41V31:
      "FINEID Gemalto S4-1 v3.1"

    case .idemiaCosmoX:
      "FINEID Idemia Cosmo X (Org)"

    case .thalesS41V40:
      "FINEID Thales S4-1 v4.0"
    }
  }

  /// Whether this card carries a printed Card Access Number (CAN) for NFC.
  public var usesCardAccessNumber: Bool {
    switch self {
    case .esteid2025, .finnishPassport, .gemaltoS41V31, .thalesS41V40:
      true

    case .idemiaCosmoX:
      false
    }
  }

  /// Default credential file prefix when resolving a directory of owner-provided
  /// credential files (`<prefix>-{can,pin1,pin2,puk}.txt`).
  public var defaultCredentialPrefix: String {
    switch self {
    case .esteid2025:
      "est"

    case .finnishPassport:
      "fin-passport"

    case .gemaltoS41V31:
      "fin-old"

    case .idemiaCosmoX:
      "org"

    case .thalesS41V40:
      "fin-new"
    }
  }
}
