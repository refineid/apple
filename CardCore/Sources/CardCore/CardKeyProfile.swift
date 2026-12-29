// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// The supported FINEID card-key profiles, resolved from a certificate's
/// public key by Security.framework.
///
/// Both the app and the token extension use the same profile. Selecting from
/// the certificate, rather than the card generation, also fails closed if a
/// later card carries an unexpected key.
public enum CardKeyProfile: Equatable, Sendable {
  /// ECDSA P-256, the curve of the second signature certificate on
  /// cards that carry one.
  case ecdsaP256

  /// ECDSA P-384.
  case ecdsaP384

  /// RSA 2048-bit, used by the FINEID S4-1 v3.1 cards.
  case rsa2048

  /// RSA 3072-bit.
  case rsa3072

  /// FINEID S4-1 v3.1 section 4.2 (S4-1v31.pdf, private RSA keys).
  private static let rsa2048KeySizeInBits = 2_048

  /// FINEID S4-1 v4.2 section 4.3.
  private static let rsa3072KeySizeInBits = 3_072

  /// SEC 2 section 2.4.2, secp256r1.
  private static let ecdsaP256KeySizeInBits = 256

  /// FINEID S4-1 v4.2 section 4.2, secp384r1 (SEC 2 section 2.5.1).
  private static let ecdsaP384KeySizeInBits = 384

  /// The Security key type constant for this profile.
  public var keyType: String {
    switch self {
    case .rsa2048, .rsa3072:
      kSecAttrKeyTypeRSA as String

    case .ecdsaP256, .ecdsaP384:
      kSecAttrKeyTypeECSECPrimeRandom as String
    }
  }

  /// The key size in bits.
  public var keySizeInBits: Int {
    switch self {
    case .rsa2048:
      Self.rsa2048KeySizeInBits

    case .rsa3072:
      Self.rsa3072KeySizeInBits

    case .ecdsaP256:
      Self.ecdsaP256KeySizeInBits

    case .ecdsaP384:
      Self.ecdsaP384KeySizeInBits
    }
  }

  /// RSA signatures occupy one modulus (RFC 8017 section 8.2.1).
  ///
  /// The supported EC profiles use equally wide R and S (RFC 7518 section 3.4).
  public var rawSignatureLength: Int {
    let width = keySizeInBits / UInt8.bitWidth
    switch self {
    case .rsa2048, .rsa3072:
      return width

    case .ecdsaP256, .ecdsaP384:
      return width + width
    }
  }

  /// Send the exact PSO:CDS response length if it fits a short APDU.
  ///
  /// A wider signature uses the transport's continuation responses.
  public var expectedSignatureLength: ExpectedResponseLength? {
    ExpectedResponseLength(count: rawSignatureLength)
  }

  /// Resolves the profile from a leaf certificate's public key facts.
  public static func resolve(fromCertificate certificate: SecCertificate) -> Self? {
    guard let key = SecCertificateCopyKey(certificate) else { return nil }
    return Self.resolve(fromPublicKey: key)
  }

  /// Resolves the profile from a public or private Security key.
  public static func resolve(fromPublicKey key: SecKey) -> Self? {
    guard
      let attributes = SecKeyCopyAttributes(key) as? [CFString: Any],
      let certificateKeyType = attributes[kSecAttrKeyType] as? String,
      let keySize = attributes[kSecAttrKeySizeInBits] as? Int
    else {
      return nil
    }
    return [Self.ecdsaP256, .ecdsaP384, .rsa2048, .rsa3072].first { profile in
      profile.keyType == certificateKeyType && profile.keySizeInBits == keySize
    }
  }
}
