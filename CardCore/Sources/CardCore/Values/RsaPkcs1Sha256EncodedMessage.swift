// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A validated RSA EMSA-PKCS1-v1_5 SHA-256 encoded message.
///
/// CryptoTokenKit can request the RSA private key primitive after
/// Security.framework has encoded the message. The card needs the original
/// digest. Only the canonical encoding for the selected modulus can supply it.
public struct RsaPkcs1Sha256EncodedMessage: Equatable, Sendable {
  /// EM starts with a zero octet and block type 01 (RFC 8017 section 9.2, step 5).
  private static let leadingZero: UInt8 = 0x00
  private static let signatureBlockType: UInt8 = 0x01

  /// PS consists of at least eight FF octets (RFC 8017 section 9.2, step 4).
  private static let paddingByte: UInt8 = 0xFF
  private static let minimumPaddingByteCount = 8

  /// Zero separates PS from DigestInfo (RFC 8017 section 9.2, step 5).
  private static let separator: UInt8 = 0x00

  /// The SHA-256 AlgorithmIdentifier in DigestInfo includes explicit NULL
  /// parameters (RFC 8017 appendix B.1 and section 9.2, note 1).
  private static let algorithmIdentifier = DerEncoder.sequence([
    DerEncoder.objectIdentifier(SignOids.sha256), DerEncoder.null(),
  ])

  /// The SHA-256 digest recovered from the validated block.
  public let digest: Data

  /// Validate the complete block before returning any digest.
  public init?(encoded: Data, profile: CardKeyProfile) {
    switch profile {
    case .ecdsaP256, .ecdsaP384:
      return nil

    case .rsa2048, .rsa3072:
      guard encoded.count == profile.rawSignatureLength else { return nil }
    }
    var body = encoded
    guard body.popFirst() == Self.leadingZero, body.popFirst() == Self.signatureBlockType
    else { return nil }

    let padding = body.prefix { $0 == Self.paddingByte }
    guard padding.count >= Self.minimumPaddingByteCount else { return nil }
    var trailer = body.dropFirst(padding.count)
    guard trailer.popFirst() == Self.separator else { return nil }

    let size = SigningHash.sha256.digestByteCount
    guard trailer.count >= size else { return nil }
    let candidate = Data(trailer.suffix(size))
    let expected = DerEncoder.sequence([
      Self.algorithmIdentifier, DerEncoder.octetString(candidate),
    ])
    guard trailer.elementsEqual(expected) else { return nil }
    digest = candidate
  }
}
