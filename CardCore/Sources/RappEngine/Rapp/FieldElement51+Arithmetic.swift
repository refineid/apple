// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

extension FieldElement51 {
  private struct CrossProducts {
    var prod0: UInt128
    var prod1: UInt128
    var prod2: UInt128
    var prod3: UInt128
    var prod4: UInt128
  }

  /// The power whose exponent is a run of one bits.
  ///
  /// Appending a run uses its width for the squarings. This keeps the
  /// shifts in the fixed addition chain tied to the powers they extend.
  private struct PowerRun {
    let value: FieldElement51
    private let width: Int

    init(_ base: FieldElement51) {
      value = base
      width = 1
    }

    private init(value: FieldElement51, width: Int) {
      self.value = value
      self.width = width
    }

    func appending(_ suffix: Self) -> Self {
      var shifted = value
      for _ in 0..<suffix.width {
        shifted = shifted.square()
      }
      return Self(value: shifted * suffix.value, width: width + suffix.width)
    }

    func repeatedTwice() -> Self {
      appending(self)
    }
  }

  /// Adding 16p before subtraction leaves four bits of room for unreduced sums.
  ///
  /// The low limb of p is the radix less the modulus offset. All higher
  /// limbs are full. Adding a multiple of p preserves the residue.
  private static let subtractionModuli: UInt64 = 16
  private static let lowLimbBias = (mask51 + 1 - modulusOffset) * subtractionModuli
  private static let upperLimbBias = mask51 * subtractionModuli

  @inline(always)
  private static func mulLimb(_ xVal: UInt64, _ yVal: UInt64) -> UInt128 {
    UInt128(xVal) * UInt128(yVal)
  }

  private static func computeCrossProducts(
    lhs: Self,
    rhs: Self
  ) -> CrossProducts {
    let termA0 = lhs.limb0
    let termA1 = lhs.limb1
    let termA2 = lhs.limb2
    let termA3 = lhs.limb3
    let termA4 = lhs.limb4

    let termB0 = rhs.limb0
    let wrappedB1 = rhs.limb1 * Self.modulusOffset
    let wrappedB2 = rhs.limb2 * Self.modulusOffset
    let wrappedB3 = rhs.limb3 * Self.modulusOffset
    let wrappedB4 = rhs.limb4 * Self.modulusOffset

    let prod0 =
      mulLimb(termA0, termB0) + mulLimb(termA4, wrappedB1) + mulLimb(termA3, wrappedB2)
      + mulLimb(termA2, wrappedB3) + mulLimb(termA1, wrappedB4)
    let prod1 =
      mulLimb(termA1, termB0) + mulLimb(termA0, rhs.limb1) + mulLimb(termA4, wrappedB2)
      + mulLimb(termA3, wrappedB3) + mulLimb(termA2, wrappedB4)
    let prod2 =
      mulLimb(termA2, termB0) + mulLimb(termA1, rhs.limb1) + mulLimb(termA0, rhs.limb2)
      + mulLimb(termA4, wrappedB3) + mulLimb(termA3, wrappedB4)
    let prod3 =
      mulLimb(termA3, termB0) + mulLimb(termA2, rhs.limb1) + mulLimb(termA1, rhs.limb2)
      + mulLimb(termA0, rhs.limb3) + mulLimb(termA4, wrappedB4)
    let prod4 =
      mulLimb(termA4, termB0) + mulLimb(termA3, rhs.limb1) + mulLimb(termA2, rhs.limb2)
      + mulLimb(termA1, rhs.limb3) + mulLimb(termA0, rhs.limb4)

    return CrossProducts(
      prod0: prod0,
      prod1: prod1,
      prod2: prod2,
      prod3: prod3,
      prod4: prod4
    )
  }

  private static func carryReduce(_ prod: CrossProducts) -> Self {
    let mask = Self.mask51
    let prod0 = prod.prod0
    var prod1 = prod.prod1
    var prod2 = prod.prod2
    var prod3 = prod.prod3
    var prod4 = prod.prod4

    prod1 += prod0 >> Self.limbBits
    var out0 = UInt64(truncatingIfNeeded: prod0) & mask

    prod2 += prod1 >> Self.limbBits
    let out1 = UInt64(truncatingIfNeeded: prod1) & mask

    prod3 += prod2 >> Self.limbBits
    let out2 = UInt64(truncatingIfNeeded: prod2) & mask

    prod4 += prod3 >> Self.limbBits
    let out3 = UInt64(truncatingIfNeeded: prod3) & mask

    let carry = UInt64(truncatingIfNeeded: prod4 >> Self.limbBits)
    let out4 = UInt64(truncatingIfNeeded: prod4) & mask

    out0 += carry * Self.modulusOffset
    var res1 = out1 + (out0 >> Self.limbBits)
    let res0 = out0 & mask
    let res2 = out2 + (res1 >> Self.limbBits)
    res1 &= mask

    return Self(limb0: res0, limb1: res1, limb2: res2, limb3: out3, limb4: out4)
  }

  internal static func + (lhs: Self, rhs: Self) -> Self {
    Self(
      limb0: lhs.limb0 + rhs.limb0,
      limb1: lhs.limb1 + rhs.limb1,
      limb2: lhs.limb2 + rhs.limb2,
      limb3: lhs.limb3 + rhs.limb3,
      limb4: lhs.limb4 + rhs.limb4
    )
  }

  internal static func - (lhs: Self, rhs: Self) -> Self {
    Self(
      limb0: (lhs.limb0 + Self.lowLimbBias) - rhs.limb0,
      limb1: (lhs.limb1 + Self.upperLimbBias) - rhs.limb1,
      limb2: (lhs.limb2 + Self.upperLimbBias) - rhs.limb2,
      limb3: (lhs.limb3 + Self.upperLimbBias) - rhs.limb3,
      limb4: (lhs.limb4 + Self.upperLimbBias) - rhs.limb4
    ).reduced()
  }

  internal static prefix func - (operand: Self) -> Self {
    Self.zero - operand
  }

  internal static func * (lhs: Self, rhs: Self) -> Self {
    carryReduce(computeCrossProducts(lhs: lhs, rhs: rhs))
  }

  /// RFC 9496 Section 4.2: Square root of a ratio of field elements.
  internal static func sqrtRatioI(
    elemU: Self,
    elemV: Self
  ) -> (wasSquare: ConstantTimeChoice, rVal: Self) {
    let denV3 = elemV.square() * elemV
    let denV7 = denV3.square() * elemV
    var resR = (elemU * denV3) * (elemU * denV7).squareRootPower()
    let check = elemV * resR.square()

    let sqrtM1Val = Self.sqrtM1
    let correctSign = ctEqual(check, elemU)
    let negativeU = -elemU
    let flippedSign = ctEqual(check, negativeU)
    let flippedSignI = ctEqual(check, negativeU * sqrtM1Val)

    let rPrime = sqrtM1Val * resR
    resR = select(rPrime, resR, when: flippedSign | flippedSignI)
    resR = resR.negated(if: resR.isNegativeChoice)
    let wasSquare = correctSign | flippedSign
    return (wasSquare, resR)
  }

  internal func doubled() -> Self {
    self + self
  }

  internal func square() -> Self {
    self * self
  }

  /// RFC 9496 section 4.2 uses the exponent (p - 5) / 8.
  ///
  /// Its binary form is 250 ones followed by 01. Build the prefix
  /// from repeated runs, then append the two final bits.
  private func squareRootPower() -> Self {
    let single = PowerRun(self)
    let seed = single.repeatedTwice().repeatedTwice().appending(single)
    let ten = seed.repeatedTwice()
    let fifty = ten.repeatedTwice().repeatedTwice().appending(ten)
    let prefix = fifty.repeatedTwice().repeatedTwice().appending(fifty)
    return prefix.value.square().square() * self
  }
}
