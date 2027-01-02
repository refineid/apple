// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

@Suite
internal struct RistrettoTests {
  /// Canonical generator from RFC 9496 section 4.
  private static let generator = "e2f2ae0a6abc4e71a884a961c500515f58e30b6aa582dd8db6a65945e08d2d76"

  /// Negative field element from RFC 9496 Appendix A.2.
  private static let negativeRepresentative =
    "ed57ffd8c914fb201471d1c3d245ce3c746fcbe63a3679d51b6a516ebebe0e20"

  /// RFC 9496 section 4.1, D in little-endian form.
  private static let edwardsD = "a3785913ca4deb75abd841414d0a700098e879777940c78c73fe6f2bee6c0352"

  /// RFC 9496 Appendix A.4, SQRT_RATIO_M1 inputs and expected representatives.
  private static let zero = "0000000000000000000000000000000000000000000000000000000000000000"
  private static let one = "0100000000000000000000000000000000000000000000000000000000000000"
  private static let two = "0200000000000000000000000000000000000000000000000000000000000000"
  private static let four = "0400000000000000000000000000000000000000000000000000000000000000"
  private static let nonsquareRoot =
    "3c5ff1b5d8e4113b871bd052f9e7bcd0582804c266ffb2d4f4203eb07fdb7c54"
  private static let inverseRoot =
    "f6ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff3f"

  /// RFC 9496 Appendix A.3, equivalent MAP inputs with distinct high bits.
  private static let fieldPrime = "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"
  private static let highBit = "0000000000000000000000000000000000000000000000000000000000000080"
  private static let allLowBits = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"
  private static let maskedInput =
    "1200000000000000000000000000000000000000000000000000000000000080"
  private static let mapOutput = "304282791023b73128d277bdcb5c7746ef2eac08dde9f2983379cb8e5ef0517f"

  @Test
  internal func fieldConversionAgreesWithThePublishedConstant() throws {
    let encoded = try Data(hex: Self.edwardsD)
    let element = try #require(FieldElement51(maskingHighBitOf: encoded))
    #expect(element == .edwardsD)
    #expect(element.canonicalBytes() == encoded)
    #expect(element - element == .zero)
    #expect(element + (-element) == .zero)
    #expect(element.doubled() - element == element)
    #expect(FieldElement51(maskingHighBitOf: encoded.dropLast()) == nil)
    #expect(FieldElement51(maskingHighBitOf: encoded + Data([0])) == nil)
  }

  @Test(
    "RFC 9496 Appendix A.4, both the square flag and the exact root",
    arguments: [
      (zero, zero, true, zero), (zero, one, true, zero), (one, zero, false, zero),
      (two, one, false, nonsquareRoot), (four, one, true, two), (one, four, true, inverseRoot),
    ])
  internal func ratio(
    numerator: String, denominator: String, square: Bool, expected: String
  ) throws {
    let top = try #require(FieldElement51(maskingHighBitOf: Data(hex: numerator)))
    let bottom = try #require(FieldElement51(maskingHighBitOf: Data(hex: denominator)))
    let result = FieldElement51.sqrtRatioI(elemU: top, elemV: bottom)
    #expect(result.wasSquare.isTrue == square)
    #expect(result.rVal.canonicalBytes().hex == expected)
  }

  @Test
  internal func canonicalPointRequiresOneExactEncoding() throws {
    let encoded = try Data(hex: Self.generator)
    let sliced = (Data([0]) + encoded).dropFirst()
    let decoded = try #require(RistrettoPoint.decompress(sliced))
    #expect(decoded.compress() == encoded)
    #expect(RistrettoPoint.decompress(encoded.dropFirst()) == nil)
    #expect(RistrettoPoint.decompress(encoded + Data([0])) == nil)
    #expect(try RistrettoPoint.decompress(Data(hex: Self.fieldPrime)) == nil)
    #expect(try RistrettoPoint.decompress(Data(hex: Self.highBit)) == nil)
    #expect(try RistrettoPoint.decompress(Data(hex: Self.one)) == nil)
    #expect(try RistrettoPoint.decompress(Data(hex: Self.negativeRepresentative)) == nil)
  }

  @Test
  internal func uniformInputMasksEachHighBitAndRequiresBothHalves() throws {
    let first = try Data(hex: Self.zero + Self.maskedInput)
    let second = try Data(hex: Self.highBit + Self.allLowBits)
    for input in [first, second] {
      let sliced = (Data([0]) + input).dropFirst()
      let mapped = try #require(RistrettoPoint.fromUniformBytes(sliced))
      #expect(mapped.compress().hex == Self.mapOutput)
    }
    #expect(RistrettoPoint.fromUniformBytes(first.dropLast()) == nil)
    #expect(RistrettoPoint.fromUniformBytes(first + Data([0])) == nil)
  }

  @Test
  internal func constantTimeChoiceCoversBoundaryWordsAndSelections() {
    let falseChoice = ConstantTimeChoice(bit: UInt8(0))
    let trueChoice = ConstantTimeChoice(bit: UInt8(1))
    #expect(!falseChoice.isTrue)
    #expect(trueChoice.isTrue)
    #expect((!falseChoice) == trueChoice)
    #expect((!trueChoice) == falseChoice)
    #expect((falseChoice | trueChoice) == trueChoice)
    #expect((falseChoice | falseChoice) == falseChoice)
    #expect((trueChoice & falseChoice) == falseChoice)
    #expect((trueChoice & trueChoice) == trueChoice)

    let highBitWord = UInt64(1) << (UInt64.bitWidth - 1)
    #expect(ConstantTimeChoice.isZero(0).isTrue)
    #expect(!ConstantTimeChoice.isNonZero(0).isTrue)
    for sample in [UInt64(1), highBitWord, UInt64.max] {
      #expect(!ConstantTimeChoice.isZero(sample).isTrue)
      #expect(ConstantTimeChoice.isNonZero(sample).isTrue)
    }

    let firstWord = highBitWord | 1
    let secondWord = UInt64.max ^ 1
    #expect(trueChoice.select(firstWord, secondWord) == firstWord)
    #expect(falseChoice.select(firstWord, secondWord) == secondWord)

    let firstByte = UInt8.max ^ 1
    let secondByte = UInt8(1)
    #expect(trueChoice.select(firstByte, secondByte) == firstByte)
    #expect(falseChoice.select(firstByte, secondByte) == secondByte)

    let sample = Data([1, 2, 3, 4])
    let sliced = (Data([0]) + sample).dropFirst()
    #expect(ConstantTimeChoice.bytesEqual(Data(), Data()).isTrue)
    #expect(ConstantTimeChoice.bytesEqual(sample, sample).isTrue)
    #expect(ConstantTimeChoice.bytesEqual(sample, sliced).isTrue)
    #expect(!ConstantTimeChoice.bytesEqual(sample, Data([0, 2, 3, 4])).isTrue)
    #expect(!ConstantTimeChoice.bytesEqual(sample, Data([1, 2, 0, 4])).isTrue)
    #expect(!ConstantTimeChoice.bytesEqual(sample, Data([1, 2, 3, 0])).isTrue)
    #expect(!ConstantTimeChoice.bytesEqual(sample, sample.dropLast()).isTrue)
    #expect(!ConstantTimeChoice.bytesEqual(sample, sample + Data([0])).isTrue)
  }

  @Test
  internal func constantTimeFieldAndPointSelectionMatchBranches() throws {
    let falseChoice = ConstantTimeChoice(bit: UInt8(0))
    let trueChoice = ConstantTimeChoice(bit: UInt8(1))
    #expect(FieldElement51.select(.edwardsD, .sqrtM1, when: trueChoice) == .edwardsD)
    #expect(FieldElement51.select(.edwardsD, .sqrtM1, when: falseChoice) == .sqrtM1)
    #expect(FieldElement51.edwardsD.negated(if: trueChoice) == -.edwardsD)
    #expect(FieldElement51.edwardsD.negated(if: falseChoice) == .edwardsD)
    #expect(FieldElement51.ctEqual(.edwardsD, .edwardsD).isTrue)
    #expect(!FieldElement51.ctEqual(.edwardsD, .sqrtM1).isTrue)

    let generatorPoint = try #require(RistrettoPoint.decompress(Data(hex: Self.generator)))
    let doubledPoint = generatorPoint.double()
    #expect(generatorPoint + generatorPoint == doubledPoint)
    #expect(generatorPoint + .identity == generatorPoint)
    #expect(generatorPoint != doubledPoint)
    #expect(generatorPoint != .identity)
    #expect(RistrettoPoint.select(generatorPoint, doubledPoint, when: trueChoice) == generatorPoint)
    #expect(RistrettoPoint.select(generatorPoint, doubledPoint, when: falseChoice) == doubledPoint)
  }

  @Test
  internal func scalarReductionAndMultiplicationHandleEdgeCasesAndCommute() throws {
    let generatorPoint = try #require(RistrettoPoint.decompress(Data(hex: Self.generator)))
    let zeroWide = Data(repeating: 0, count: RappCpaceConstants.wideScalarSize)
    #expect(throws: RappCpaceError.invalidScalar) {
      _ = try CpaceScalar(randomBytes: zeroWide)
    }

    // Group order l in little-endian, zero-padded to 64 bytes, reduces to 0.
    let orderLittleEndian = try Data(
      hex: "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010")
    let upperZeroPad = Data(repeating: 0, count: FieldElement51.encodedByteCount)
    #expect(throws: RappCpaceError.invalidScalar) {
      _ = try CpaceScalar(randomBytes: orderLittleEndian + upperZeroPad)
    }

    // l + 1 reduces to 1, so (l + 1) * G == G.
    var orderPlusOne = orderLittleEndian
    orderPlusOne[orderPlusOne.startIndex] &+= 1
    let scalarOne = try CpaceScalar(randomBytes: orderPlusOne + upperZeroPad)
    #expect(scalarOne.multiplied(by: generatorPoint) == generatorPoint)

    // l - 1 satisfies (l - 1) * G + G == identity.
    var orderMinusOne = orderLittleEndian
    orderMinusOne[orderMinusOne.startIndex] &-= 1
    let scalarMinusOne = try CpaceScalar(randomBytes: orderMinusOne + upperZeroPad)
    #expect(scalarMinusOne.multiplied(by: generatorPoint) + generatorPoint == .identity)

    // Full-width high-bit and alternating scalars commute: a * (b * G) == b * (a * G).
    let highBytes = Data(repeating: UInt8.max, count: RappCpaceConstants.wideScalarSize)
    let alternatingBytes = try Data(
      hex:
        "55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa"
        + "aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55aa55")
    let scalarAlpha = try CpaceScalar(randomBytes: highBytes)
    let scalarBeta = try CpaceScalar(randomBytes: alternatingBytes)
    let leftShared = scalarAlpha.multiplied(by: scalarBeta.multiplied(by: generatorPoint))
    let rightShared = scalarBeta.multiplied(by: scalarAlpha.multiplied(by: generatorPoint))
    #expect(leftShared == rightShared)
    #expect(leftShared != .identity)
  }
}
