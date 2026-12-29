// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// Raw response sizes from the signature specifications, independent of
/// CardKeyProfile and the short APDU representation.
internal enum SignatureFixture: Int, CaseIterable, Sendable {
  /// SEC 2 section 2.4.2 and RFC 7518 section 3.4 (R || S).
  case p256 = 64

  /// FINEID S4-1 v4.2 section 4.2 and RFC 7518 section 3.4.
  case p384 = 96

  /// FINEID S4-1 v3.1 section 4.2 and RFC 8017 section 8.2.1.
  case rsa2048 = 256

  /// FINEID S4-1 v4.2 section 4.3 and RFC 8017 section 8.2.1.
  case rsa3072 = 384

  internal var signatureBytes: Int { rawValue }

  internal var keyBytes: Int {
    switch self {
    case .p256, .p384:
      // RFC 7518 section 3.4 concatenates two equal-width integers.
      let components = 2
      return signatureBytes / components

    case .rsa2048, .rsa3072:
      return signatureBytes
    }
  }

  internal var profile: CardKeyProfile {
    switch self {
    case .p256:
      .ecdsaP256
    case .p384:
      .ecdsaP384
    case .rsa2048:
      .rsa2048
    case .rsa3072:
      .rsa3072
    }
  }
}
