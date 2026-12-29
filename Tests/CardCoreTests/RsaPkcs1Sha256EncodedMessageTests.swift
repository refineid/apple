// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct RsaPkcs1Sha256EncodedMessageTests {
  private typealias Fixture = RsaEncodingFixture
  private typealias Message = RsaPkcs1Sha256EncodedMessage

  @Test(arguments: [SignatureFixture.rsa2048, .rsa3072])
  internal func acceptsExactBlockAndNonzeroStartIndex(_ key: SignatureFixture) throws {
    let encoded = Fixture.block(key)
    let framing = Data("framing".utf8)
    let slice = (framing + encoded).dropFirst(framing.count)
    #expect(slice.startIndex != 0)
    for input in [encoded, slice] {
      let decoded = try #require(Message(encoded: input, profile: key.profile))
      #expect(decoded.digest == Fixture.digest)
    }
  }

  @Test(arguments: [SignatureFixture.rsa2048, .rsa3072])
  internal func refusesEveryWrongWidthAndProfile(_ key: SignatureFixture) {
    let encoded = Fixture.block(key)
    for size in encoded.indices {
      #expect(Message(encoded: encoded.prefix(size), profile: key.profile) == nil)
    }
    #expect(Message(encoded: encoded + Data("x".utf8), profile: key.profile) == nil)
    for other in [CardKeyProfile.rsa2048, .rsa3072, .ecdsaP256, .ecdsaP384]
    where other != key.profile {
      #expect(Message(encoded: encoded, profile: other) == nil)
    }
  }

  @Test(arguments: [SignatureFixture.rsa2048, .rsa3072])
  internal func requiresEveryByteBeforeTheDigest(_ key: SignatureFixture) {
    let encoded = Fixture.block(key)
    for index in encoded.dropLast(Fixture.digest.count).indices {
      var damaged = encoded
      damaged[index] ^= 1
      #expect(Message(encoded: damaged, profile: key.profile) == nil)
    }
    // A caller can supply any digest of the stated width.
    let other = Data(Fixture.digest.reversed())
    let changed = Fixture.block(key, prefix: Fixture.sha256, digest: other)
    #expect(Message(encoded: changed, profile: key.profile)?.digest == other)
  }

  @Test(arguments: [SignatureFixture.p256, .p384])
  internal func matchingTheWidthIsInsufficientForAnEcProfile(_ key: SignatureFixture) {
    let encoded = Fixture.block(key)
    #expect(encoded.count == key.signatureBytes)
    #expect(Message(encoded: encoded, profile: key.profile) == nil)
  }

  @Test
  internal func requiresExactSeparatorAndDigestInfoAtConstantModulusWidth() {
    // SHA-256 AlgorithmIdentifier without the RFC 8017 appendix B.1 NULL.
    let omittedNull = WireHex.data("302F300B06096086480165030402010420")
    let surplus = Data("x".utf8) + Fixture.sha256
    let badTrailers = [omittedNull, surplus].map { prefix in
      Fixture.block(.rsa2048, prefix: prefix, digest: Fixture.digest)
    }
    for block in Fixture.prematureSeparators + badTrailers {
      #expect(block.count == SignatureFixture.rsa2048.signatureBytes)
      #expect(Message(encoded: block, profile: .rsa2048) == nil)
    }
  }

  @Test
  internal func refusesAnotherDigestInfoAlgorithmWithTheSameWidth() {
    let different = Fixture.block(
      .rsa3072, prefix: Fixture.sha512TruncatedTo256, digest: Fixture.digest)
    #expect(Message(encoded: different, profile: .rsa3072) == nil)
  }
}
