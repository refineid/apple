// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Public-key profile the requester expects, checked again by the authorizer.
internal enum CardKeyProfile: String, CaseIterable, Equatable, Sendable {
  case ecdsaP256 = "ecdsa_p256"
  case ecdsaP384 = "ecdsa_p384"
  case rsa2048 = "rsa_2048"
  case rsa3072 = "rsa_3072"

  /// Raw P1363 coordinate pair or RSA modulus width in bytes (RAPP section 9.2).
  private enum SignatureSize: Int {
    case ecdsaP256 = 64
    case ecdsaP384 = 96
    case rsa2048 = 256
    case rsa3072 = 384
  }

  internal var signatureBytes: Int {
    switch self {
    case .ecdsaP256:
      SignatureSize.ecdsaP256.rawValue
    case .ecdsaP384:
      SignatureSize.ecdsaP384.rawValue
    case .rsa2048:
      SignatureSize.rsa2048.rawValue
    case .rsa3072:
      SignatureSize.rsa3072.rawValue
    }
  }

  /// Whether this is an elliptic-curve key rather than an RSA key.
  internal var isElliptic: Bool {
    switch self {
    case .ecdsaP256, .ecdsaP384:
      true

    case .rsa2048, .rsa3072:
      false
    }
  }
}
