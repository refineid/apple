// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import CardCore

@Suite
internal struct EcdsaSignatureTests {
  /// X.690 section 8.3, the minimal positive INTEGER pair R=1 and S=2.
  private static let smallPair = WireHex.data("3006020101020102")

  @Test(arguments: [SignatureFixture.p256, .p384])
  internal func positiveIntegersDropOnlyRedundantPadding(_ fixture: SignatureFixture) {
    let zeros = Data(repeating: 0, count: fixture.keyBytes - 1)
    let pair = zeros + WireHex.data("01") + zeros + WireHex.data("02")
    #expect(EcdsaSignature.derFromRawConcatenation(pair) == Self.smallPair)
    #expect(fixture.profile.rawSignature(fromWire: Self.smallPair) == pair)

    // X.690 section 8.3 requires an additional positive sign octet for R.
    let signBitSet = zeros + WireHex.data("80") + zeros + WireHex.data("01")
    let signed = WireHex.data("300702020080020101")
    #expect(EcdsaSignature.derFromRawConcatenation(signBitSet) == signed)
    #expect(fixture.profile.rawSignature(fromWire: signed) == signBitSet)
  }

  @Test
  internal func smallZeroAndUnequalComponentsCannotBecomeSignatures() {
    #expect(EcdsaSignature.derFromRawConcatenation(Data()) == nil)
    #expect(EcdsaSignature.derFromRawConcatenation(Data("ab".utf8)) == nil)
    let field = SignatureFixture.p384.keyBytes
    let zero = Data(repeating: 0, count: field)
    let positive = Data(repeating: 1, count: field)
    for malformed in [zero + positive, positive + zero, positive + positive.dropLast()] {
      #expect(EcdsaSignature.derFromRawConcatenation(malformed) == nil)
    }
  }

  @Test
  internal func rejectsIncompleteAndNonCanonicalDer() {
    // X.690 sections 8.3 and 10.1. Each sequence changes one structural rule.
    let emptyInteger = WireHex.data("30050200020101")
    let zeroInteger = WireHex.data("3006020100020101")
    let negativeInteger = WireHex.data("3006020180020101")
    let redundantSign = WireHex.data("300702020001020101")
    let longSequenceLength = WireHex.data("308106020101020102")
    let longIntegerLength = WireHex.data("300702810101020102")
    let extraInteger = WireHex.data("3009020101020102020103")
    let extraOctet = Self.smallPair + Data("x".utf8)
    let wrongTag = WireHex.data("3006040101020102")
    let truncated = Self.smallPair.dropLast()
    for malformed in [
      emptyInteger, zeroInteger, negativeInteger, redundantSign, longSequenceLength,
      longIntegerLength, extraInteger, extraOctet, wrongTag, truncated,
    ] {
      #expect(CardKeyProfile.ecdsaP384.rawSignature(fromWire: malformed) == nil)
    }
  }

  @Test
  internal func cardWidthAndCurveAreIndependentOfDerSize() {
    // A positive magnitude one octet wider than P-256 fits in P-384.
    let tooWide = Data(repeating: 1, count: SignatureFixture.p256.keyBytes + 1)
    let pair = DerEncoder.sequence([DerEncoder.unsignedInteger(tooWide), DerEncoder.integer(1)])
    #expect(CardKeyProfile.ecdsaP256.rawSignature(fromWire: pair) == nil)
    #expect(CardKeyProfile.ecdsaP384.rawSignature(fromWire: pair) != nil)
    let wrongCurve = Data(repeating: 1, count: SignatureFixture.p384.signatureBytes)
    #expect(EcdsaSignature.derFromRawConcatenation(wrongCurve, curve: .p256) == nil)
  }

  @Test
  internal func cardWidthsMatchCryptoKitInBothDirections() throws {
    let message = Data("document".utf8)
    let smaller = try P256.Signing.PrivateKey().signature(for: message)
    let larger = try P384.Signing.PrivateKey().signature(for: message)
    func compare(_ profile: CardKeyProfile, raw: Data, der: Data) {
      let framing = Data("framing".utf8)
      let rawSlice = (framing + raw).dropFirst(framing.count)
      let derSlice = (framing + der).dropFirst(framing.count)
      #expect(EcdsaSignature.derFromRawConcatenation(rawSlice) == der)
      #expect(profile.rawSignature(fromWire: derSlice) == raw)
    }
    compare(.ecdsaP256, raw: smaller.rawRepresentation, der: smaller.derRepresentation)
    compare(.ecdsaP384, raw: larger.rawRepresentation, der: larger.derRepresentation)
  }

  @Test
  internal func nonOctetAlignedP521UsesCanonicalLongForm() throws {
    // RFC 7518 section 3.4 rounds each 521-bit integer to 66 octets.
    let expectedSize = 132
    let signature = try P521.Signing.PrivateKey().signature(for: Data("XML".utf8))
    let raw = signature.rawRepresentation
    let der = signature.derRepresentation
    #expect(raw.count == expectedSize)
    #expect(EcdsaSignature.derFromRawConcatenation(raw, curve: .p521) == der)
    #expect(EcdsaSignature.rawConcatenation(fromDer: der, curve: .p521) == raw)
    // RFC 7518 section 3.4 leaves seven unused bits per P-521 component.
    let componentBytes = 66
    let firstOutside = WireHex.data("02") + Data(repeating: 0, count: componentBytes - 1)
    let positive = Data(repeating: 0, count: componentBytes - 1) + WireHex.data("01")
    for outside in [firstOutside + positive, positive + firstOutside] {
      #expect(EcdsaSignature.derFromRawConcatenation(outside, curve: .p521) == nil)
    }
  }

  @Test(arguments: [SignatureFixture.rsa2048, .rsa3072])
  internal func rsaNeedsOneModulusInEveryConsumer(_ fixture: SignatureFixture) {
    let signature = Data(repeating: 1, count: fixture.signatureBytes)
    #expect(fixture.profile.rawSignature(fromWire: signature) == signature)
    #expect(fixture.profile.rawSignature(fromWire: signature.dropLast()) == nil)
    #expect(fixture.profile.rawSignature(fromWire: signature + Data("x".utf8)) == nil)
  }
}
