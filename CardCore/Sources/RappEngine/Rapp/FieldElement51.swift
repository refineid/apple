// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A field element modulo 2^255 - 19, in five little-endian 51-bit limbs.
internal struct FieldElement51: Equatable, Sendable {
  /// Decimal values as printed in RFC 9496 section 4.1.
  private enum Constants {
    /// RFC 9496 section 4.1, D.
    static let edwardsD: StaticBigInt =
      37_095_705_934_669_439_343_138_083_508_754_565_189_542_113_879_843_219_016_388_785_533_085_940_283_555

    /// RFC 9496 section 4.1, SQRT_M1.
    static let sqrtM1: StaticBigInt =
      19_681_161_376_707_505_956_807_079_304_988_542_015_446_066_515_923_890_162_744_021_073_123_829_784_752

    /// RFC 9496 section 4.1, SQRT_AD_MINUS_ONE.
    static let sqrtAdMinusOne: StaticBigInt =
      25_063_068_953_384_623_474_111_414_158_702_152_701_244_531_502_492_656_460_079_210_482_610_430_750_235

    /// RFC 9496 section 4.1, INVSQRT_A_MINUS_D.
    static let invsqrtAMinusD: StaticBigInt =
      54_469_307_008_909_316_920_995_813_868_745_141_605_393_597_292_927_456_921_205_312_896_311_721_017_578

    /// RFC 9496 section 4.1, ONE_MINUS_D_SQ.
    static let oneMinusDSq: StaticBigInt =
      1_159_843_021_668_779_879_193_775_521_855_586_647_937_357_759_715_417_654_439_879_720_876_111_806_838

    /// RFC 9496 section 4.1, D_MINUS_ONE_SQ.
    static let dMinusOneSq: StaticBigInt =
      40_440_834_346_308_536_858_101_042_469_323_190_826_248_399_146_238_708_352_240_133_220_865_137_265_952
  }

  /// RFC 9496 section 4.3.1 encodes the field representative in 32 octets.
  internal static let encodedByteCount = 32

  /// Five equal limbs cover the 255 field bits, leaving headroom for carries.
  internal static let limbBits = 51
  internal static let mask51: UInt64 = (1 << limbBits) - 1

  /// RFC 7748 section 4.1 defines p = 2^255 - 19.
  internal static let modulusOffset: UInt64 = 19

  internal static let zero = Self(limb0: 0, limb1: 0, limb2: 0, limb3: 0, limb4: 0)
  internal static let one = Self(limb0: 1, limb1: 0, limb2: 0, limb3: 0, limb4: 0)
  internal static let minusOne = -one
  internal static let edwardsD = Self(constant: Constants.edwardsD)
  internal static let sqrtM1 = Self(constant: Constants.sqrtM1)
  internal static let sqrtAdMinusOne = Self(constant: Constants.sqrtAdMinusOne)
  internal static let invsqrtAMinusD = Self(constant: Constants.invsqrtAMinusD)
  internal static let oneMinusDSq = Self(constant: Constants.oneMinusDSq)
  internal static let dMinusOneSq = Self(constant: Constants.dMinusOneSq)

  internal let limb0: UInt64
  internal let limb1: UInt64
  internal let limb2: UInt64
  internal let limb3: UInt64
  internal let limb4: UInt64

  internal var isNegativeChoice: ConstantTimeChoice {
    ConstantTimeChoice(bit: canonical().limb0 & 1)
  }

  internal var isNegative: Bool { isNegativeChoice.isTrue }

  internal var isZeroChoice: ConstantTimeChoice { Self.ctEqual(self, .zero) }

  internal var isZero: Bool { isZeroChoice.isTrue }

  internal init(
    limb0: UInt64,
    limb1: UInt64,
    limb2: UInt64,
    limb3: UInt64,
    limb4: UInt64
  ) {
    self.limb0 = limb0
    self.limb1 = limb1
    self.limb2 = limb2
    self.limb3 = limb3
    self.limb4 = limb4
  }

  private init(constant: StaticBigInt) {
    self.init { constant.littleEndianByte(at: $0) }
  }

  /// RFC 9496 section 4.3.4 MAP uses the low 255 bits of one exact-width input.
  ///
  /// Decoding a transmitted point also requires comparing its canonical
  /// encoding with the original input, including the top bit.
  internal init?(maskingHighBitOf bytes: Data) {
    guard bytes.count == Self.encodedByteCount else { return nil }
    self.init { bytes[bytes.startIndex + $0] }
  }

  /// Read a whole octet whenever the next limb needs more bits.
  private init(byteAt: (Int) -> UInt8) {
    var offset = 0
    var buffer: UInt64 = 0
    var available = 0
    func nextLimb() -> UInt64 {
      while available < Self.limbBits {
        buffer |= UInt64(byteAt(offset)) << available
        available += UInt8.bitWidth
        offset += 1
      }
      let limb = buffer & Self.mask51
      buffer >>= Self.limbBits
      available -= Self.limbBits
      return limb
    }
    limb0 = nextLimb()
    limb1 = nextLimb()
    limb2 = nextLimb()
    limb3 = nextLimb()
    limb4 = nextLimb()
  }

  internal static func ctEqual(_ lhs: Self, _ rhs: Self) -> ConstantTimeChoice {
    let left = lhs.canonical()
    let right = rhs.canonical()
    let difference =
      (left.limb0 ^ right.limb0)
      | (left.limb1 ^ right.limb1)
      | (left.limb2 ^ right.limb2)
      | (left.limb3 ^ right.limb3)
      | (left.limb4 ^ right.limb4)
    return ConstantTimeChoice.isZero(difference)
  }

  internal static func select(
    _ ifTrue: Self,
    _ ifFalse: Self,
    when choice: ConstantTimeChoice
  ) -> Self {
    Self(
      limb0: choice.select(ifTrue.limb0, ifFalse.limb0),
      limb1: choice.select(ifTrue.limb1, ifFalse.limb1),
      limb2: choice.select(ifTrue.limb2, ifFalse.limb2),
      limb3: choice.select(ifTrue.limb3, ifFalse.limb3),
      limb4: choice.select(ifTrue.limb4, ifFalse.limb4)
    )
  }

  internal static func == (lhs: Self, rhs: Self) -> Bool {
    ctEqual(lhs, rhs).isTrue
  }

  internal func negated(if choice: ConstantTimeChoice) -> Self {
    Self.select(-self, self, when: choice)
  }

  /// Weak reduction to keep limbs within 51 bits.
  internal func reduced() -> Self {
    let mask = Self.mask51
    let carry0 = limb0 >> Self.limbBits
    let carry1 = limb1 >> Self.limbBits
    let carry2 = limb2 >> Self.limbBits
    let carry3 = limb3 >> Self.limbBits
    let carry4 = limb4 >> Self.limbBits

    var out0 = (limb0 & mask) + carry4 * Self.modulusOffset
    var out1 = (limb1 & mask) + carry0
    let out2 = (limb2 & mask) + carry1
    let out3 = (limb3 & mask) + carry2
    let out4 = (limb4 & mask) + carry3

    out1 += out0 >> Self.limbBits
    out0 &= mask

    return Self(limb0: out0, limb1: out1, limb2: out2, limb3: out3, limb4: out4)
  }

  /// Reduce into the canonical range shared by equality, sign and encoding.
  private func canonical() -> Self {
    let red = reduced().reduced()
    var elem0 = red.limb0
    var elem1 = red.limb1
    var elem2 = red.limb2
    var elem3 = red.limb3
    var elem4 = red.limb4

    var quotient = (elem0 + Self.modulusOffset) >> Self.limbBits
    quotient = (elem1 + quotient) >> Self.limbBits
    quotient = (elem2 + quotient) >> Self.limbBits
    quotient = (elem3 + quotient) >> Self.limbBits
    quotient = (elem4 + quotient) >> Self.limbBits

    elem0 += Self.modulusOffset * quotient
    let mask = Self.mask51
    elem1 += elem0 >> Self.limbBits
    elem0 &= mask
    elem2 += elem1 >> Self.limbBits
    elem1 &= mask
    elem3 += elem2 >> Self.limbBits
    elem2 &= mask
    elem4 += elem3 >> Self.limbBits
    elem3 &= mask
    elem4 &= mask

    return Self(
      limb0: elem0,
      limb1: elem1,
      limb2: elem2,
      limb3: elem3,
      limb4: elem4
    )
  }

  /// RFC 9496 section 4.3.2 serializes the representative little-endian.
  internal func canonicalBytes() -> Data {
    let value = canonical()
    let limbs: InlineArray = [value.limb0, value.limb1, value.limb2, value.limb3, value.limb4]
    var bytes = Data(capacity: Self.encodedByteCount)
    var buffer: UInt64 = 0
    var available = 0
    for index in limbs.indices {
      buffer |= limbs[index] << available
      available += Self.limbBits
      while available >= UInt8.bitWidth {
        bytes.append(UInt8(truncatingIfNeeded: buffer))
        buffer >>= UInt8.bitWidth
        available -= UInt8.bitWidth
      }
    }
    if available > 0 { bytes.append(UInt8(buffer)) }
    return bytes
  }
}
