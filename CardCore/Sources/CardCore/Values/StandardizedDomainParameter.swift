// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Standardized domain parameter identifiers (ICAO Doc 9303 Part 11,
/// section 9.5.1, table 12, and BSI TR-03110-3, table 4).
///
/// Identifiers name groups. Only PaceDomain selects the supported subset.
internal enum StandardizedDomainParameter: UInt8, CaseIterable, Sendable {
  case modp1024Order160 = 0
  case modp2048Order224 = 1
  case modp2048Order256 = 2
  case nistP192 = 8
  case brainpoolP192r1 = 9
  case nistP224 = 10
  case brainpoolP224r1 = 11
  case nistP256 = 12
  case brainpoolP256r1 = 13
  case brainpoolP320r1 = 14
  case nistP384 = 15
  case brainpoolP384r1 = 16
  case brainpoolP512r1 = 17
  case nistP521 = 18

  internal var name: String {
    switch self {
    case .modp1024Order160:
      "1024-bit MODP group with 160-bit prime order subgroup"

    case .modp2048Order224:
      "2048-bit MODP group with 224-bit prime order subgroup"

    case .modp2048Order256:
      "2048-bit MODP group with 256-bit prime order subgroup"

    case .nistP192:
      "NIST P-192 (secp192r1)"

    case .brainpoolP192r1:
      "brainpoolP192r1"

    case .nistP224:
      "NIST P-224 (secp224r1)"

    case .brainpoolP224r1:
      "brainpoolP224r1"

    case .nistP256:
      "NIST P-256 (secp256r1)"

    case .brainpoolP256r1:
      "brainpoolP256r1"

    case .brainpoolP320r1:
      "brainpoolP320r1"

    case .nistP384:
      "NIST P-384 (secp384r1)"

    case .brainpoolP384r1:
      "brainpoolP384r1"

    case .brainpoolP512r1:
      "brainpoolP512r1"

    case .nistP521:
      "NIST P-521 (secp521r1)"
    }
  }
}
