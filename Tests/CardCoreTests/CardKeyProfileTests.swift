// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoKit
import Foundation
import Security
import Testing

/// Certificate-key profile selection and shared signature normalization.
@Suite
internal struct CardKeyProfileTests {
  private enum FixtureError: Error {
    case keyCreation
  }

  /// Builds a transient test key; no key material is persisted.
  private static func key(type: CFString, bits: Int) throws -> SecKey {
    let attributes: [CFString: Any] = [
      kSecAttrKeyType: type,
      kSecAttrKeySizeInBits: bits,
    ]
    var error: Unmanaged<CFError>?
    guard
      let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error)
    else {
      _ = error?.takeRetainedValue()
      throw FixtureError.keyCreation
    }
    return key
  }

  @Test(arguments: SignatureFixture.allCases)
  internal func resolvesSupportedCardKeyProfiles(_ fixture: SignatureFixture) throws {
    let profile = fixture.profile
    let type: CFString
    switch fixture {
    case .p256, .p384:
      type = kSecAttrKeyTypeECSECPrimeRandom

    case .rsa2048, .rsa3072:
      type = kSecAttrKeyTypeRSA
    }
    let key = try Self.key(type: type, bits: fixture.keyBytes * UInt8.bitWidth)
    #expect(CardKeyProfile.resolve(fromPublicKey: key) == profile)
    #expect(profile.rawSignatureLength == fixture.signatureBytes)
    if fixture == .rsa3072 {
      #expect(profile.expectedSignatureLength == nil)
    } else {
      #expect(profile.expectedSignatureLength?.count == fixture.signatureBytes)
    }
  }

  @Test(arguments: [CardKeyProfile.rsa2048, .rsa3072])
  internal func rsaRequestPreservesAndLocallyVerifiesTheCardResult(
    _ profile: CardKeyProfile
  ) throws {
    let privateKey = try Self.key(
      type: kSecAttrKeyTypeRSA,
      bits: profile.keySizeInBits
    )
    let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
    let digest = Data(SHA384.hash(data: Data("old-card-pdf".utf8)))
    var error: Unmanaged<CFError>?
    let signature = try #require(
      SecKeyCreateSignature(
        privateKey,
        .rsaSignatureDigestPKCS1v15SHA384,
        digest as CFData,
        &error
      ) as Data?
    )
    let request = try #require(
      SignRequest.resolve(
        profile: profile,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
        digest: digest
      )
    )

    #expect(request.wireSignature(from: signature) == signature)
    #expect(request.isSatisfied(by: signature, from: publicKey))
    var corrupted = signature
    corrupted[corrupted.startIndex] ^= 1
    #expect(!request.isSatisfied(by: corrupted, from: publicKey))
    #expect(request.wireSignature(from: Data(signature.dropLast())) == nil)
    let imprint = try QualifiedDocumentCms.signatureTimestampDigest(
      signatureValue: signature
    )
    #expect(imprint == Data(SHA384.hash(data: signature)))
    #expect(
      imprint
        != Data(SHA384.hash(data: DerEncoder.octetString(signature)))
    )
  }

  @Test
  internal func signatureTimestampHashesTheExactStoredValue() throws {
    let digest = SHA384.hash(data: Data("PDF test".utf8))
    let signature = try P384.Signing.PrivateKey().signature(for: digest)
    let request = try #require(
      SignRequest.resolve(
        profile: .ecdsaP384,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .ecdsa),
        digest: Data(digest)
      )
    )
    let raw = signature.rawRepresentation
    let stored = try #require(request.wireSignature(from: raw))
    #expect(stored == signature.derRepresentation)
    let imprint = try QualifiedDocumentCms.signatureTimestampDigest(
      signatureValue: stored
    )

    #expect(imprint == Data(SHA384.hash(data: stored)))
    #expect(imprint != Data(SHA384.hash(data: raw)))
    #expect(imprint != Data(SHA384.hash(data: DerEncoder.octetString(stored))))
  }

  @Test
  internal func p384TimestampCoversTheDerSignOctet() throws {
    // X.690 section 8.3. R needs a sign octet, S drops leading zeros.
    let fieldBytes = SignatureFixture.p384.keyBytes
    let highBit = WireHex.data("80")
    let positive = WireHex.data("01")
    let zeros = Data(repeating: 0, count: fieldBytes - highBit.count)
    let raw = highBit + zeros + zeros + positive
    let expected = WireHex.data("303602310080") + zeros + WireHex.data("020101")
    let request = try #require(
      SignRequest.resolve(
        profile: .ecdsaP384,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .ecdsa),
        digest: Data(SHA384.hash(data: Data("document".utf8)))))
    let stored = try #require(request.wireSignature(from: raw))
    #expect(stored == expected)
    let imprint = try QualifiedDocumentCms.signatureTimestampDigest(signatureValue: stored)
    #expect(imprint == Data(SHA384.hash(data: expected)))
  }

  @Test
  internal func rsa2048ResolvesTokenSigningSchemes() throws {
    let digest = RsaEncodingFixture.digest
    let pkcs1 = try #require(
      SignRequest.resolve(
        profile: .rsa2048,
        algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
        digest: digest
      )
    )
    let pss = try #require(
      SignRequest.resolve(
        profile: .rsa2048,
        algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPss),
        digest: digest
      )
    )

    #expect(pkcs1.verifyAlgorithm == .rsaSignatureDigestPKCS1v15SHA256)
    #expect(pss.verifyAlgorithm == .rsaSignatureDigestPSSSHA256)
    #expect(pkcs1.expectedSignatureLength?.count == SignatureFixture.rsa2048.signatureBytes)
    #expect(pss.expectedSignatureLength?.count == SignatureFixture.rsa2048.signatureBytes)
  }

  @Test
  internal func signingDigestWidthsMatchKnownOutputs() {
    let message = Data("abc".utf8)
    // RFC 6234, SHA224 test 1. CryptoKit does not expose a SHA-224 type.
    let sha224 = WireHex.data("23097D223405D8228642A477BDA255B32AADBCE4BDA0B3F7E36C9DA7")
    #expect(SigningHash.sha1.digestByteCount == Data(Insecure.SHA1.hash(data: message)).count)
    #expect(SigningHash.sha224.digestByteCount == sha224.count)
    #expect(SigningHash.sha256.digestByteCount == Data(SHA256.hash(data: message)).count)
    #expect(SigningHash.sha384.digestByteCount == Data(SHA384.hash(data: message)).count)
    #expect(SigningHash.sha512.digestByteCount == Data(SHA512.hash(data: message)).count)
  }

  @Test
  internal func contradictoryRequestsAreRefused() {
    #expect(
      SignRequest.resolve(
        profile: .ecdsaP384,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
        digest: Data(SHA384.hash(data: Data("PDF test".utf8)))
      ) == nil
    )
    #expect(
      SignRequest.resolve(
        profile: .rsa3072,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
        digest: RsaEncodingFixture.digest
      ) == nil
    )
  }
}
