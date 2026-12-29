// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A 384-bit unsigned integer held as six little-endian 64-bit limbs.
///
/// Limb zero is the least significant. The field and curve operations
/// choose their own modulus. Addition and subtraction report the carry
/// or borrow that crosses the fixed-width boundary.
@diagnose(StrictMemorySafety, as: error)
public struct U384: Equatable, Comparable, Sendable {
  /// The number of limbs follows the fixed storage used for zero.
  public static let limbCount = zero.limbs.count

  /// The width of one limb in bits.
  internal static let limbBits = UInt64.bitWidth

  /// The number of bytes in one limb.
  private static let bytesPerLimb = limbBits / UInt8.bitWidth

  /// The fixed width of the big-endian encoding, 48 bytes for 384 bits.
  public static let byteCount = limbCount * bytesPerLimb

  /// The total width in bits.
  public static let bitCount = limbCount * limbBits

  /// The additive identity.
  public static let zero = Self()

  /// The multiplicative identity.
  public static let one = Self(1)

  /// Little-endian inline storage, one word for each limb of a 384-bit integer.
  internal var limbs: InlineArray = [UInt64.zero, 0, 0, 0, 0, 0]

  /// True when every limb is zero.
  public var isZero: Bool {
    for index in limbs.indices where limbs[index] != 0 {
      return false
    }
    return true
  }

  /// The index of the most significant set bit, or nil when the value is
  /// zero.
  ///
  /// Scalar multiplication starts at this bit so a small scalar costs a
  /// small number of doublings.
  internal var highestSetBitIndex: Int? {
    for limb in limbs.indices.reversed()
    where limbs[limb] != 0 {
      return limb * Self.limbBits + (Self.limbBits - 1 - limbs[limb].leadingZeroBitCount)
    }
    return nil
  }

  /// Zero.
  public init() {
    self.init(0)
  }

  /// A small value that fits in the least significant limb.
  public init(_ value: UInt64) {
    limbs[0] = value
  }

  /// The value with the six given little-endian limbs.
  ///
  /// Total by construction: the compiler enforces exactly six limbs, so
  /// there is no count to validate and no parse to unwrap. This is how the
  /// curve constants in `BrainpoolP384r1Values` are written.
  internal init(
    limb0: UInt64,
    limb1: UInt64,
    limb2: UInt64,
    limb3: UInt64,
    limb4: UInt64,
    limb5: UInt64
  ) {
    limbs = [limb0, limb1, limb2, limb3, limb4, limb5]
  }

  /// The value encoded by up to `byteCount` big-endian bytes, or nil when
  /// the input is wider than 384 bits.
  ///
  /// Short inputs are left-padded with zeros, matching how card and TLS
  /// wire formats carry fixed-width field elements.
  public init?(bigEndianBytes: Data) {
    guard bigEndianBytes.count <= Self.byteCount else { return nil }
    for (offset, byte) in bigEndianBytes.reversed().enumerated() {
      let (limb, position) = offset.quotientAndRemainder(dividingBy: Self.bytesPerLimb)
      limbs[limb] |= UInt64(byte) << (position * UInt8.bitWidth)
    }
  }

  /// Two values are equal when all six limbs match.
  public static func == (lhs: Self, rhs: Self) -> Bool {
    for index in lhs.limbs.indices where lhs.limbs[index] != rhs.limbs[index] {
      return false
    }
    return true
  }

  /// Orders two values by magnitude, most significant limb first.
  public static func < (lhs: Self, rhs: Self) -> Bool {
    for index in lhs.limbs.indices.reversed()
    where lhs.limbs[index] != rhs.limbs[index] {
      return lhs.limbs[index] < rhs.limbs[index]
    }
    return false
  }

  /// The sum modulo 2^384 together with the carry that left the window.
  ///
  /// The caller decides what the carry means; this type knows no modulus.
  internal static func addingReportingCarry(
    _ lhs: Self,
    _ rhs: Self
  ) -> (sum: Self, carry: UInt64) {
    var out = Self()
    var carry: UInt64 = 0
    for index in out.limbs.indices {
      let (partial, firstOverflow) = lhs.limbs[index].addingReportingOverflow(rhs.limbs[index])
      let (total, secondOverflow) = partial.addingReportingOverflow(carry)
      out.limbs[index] = total
      carry = (firstOverflow ? 1 : 0) + (secondOverflow ? 1 : 0)
    }
    return (out, carry)
  }

  /// The difference modulo 2^384 together with the borrow that left the
  /// window.
  internal static func subtractingReportingBorrow(
    _ lhs: Self,
    _ rhs: Self
  ) -> (difference: Self, borrow: UInt64) {
    var out = Self()
    var borrow: UInt64 = 0
    for index in out.limbs.indices {
      let (partial, firstBorrow) = lhs.limbs[index]
        .subtractingReportingOverflow(rhs.limbs[index])
      let (total, secondBorrow) = partial.subtractingReportingOverflow(borrow)
      out.limbs[index] = total
      borrow = (firstBorrow ? 1 : 0) + (secondBorrow ? 1 : 0)
    }
    return (out, borrow)
  }

  /// The fixed-width 48-byte big-endian encoding.
  public func bigEndianBytes() -> Data {
    var encoded = Data(capacity: Self.byteCount)
    for limb in limbs.indices.reversed() {
      let value = limbs[limb]
      for offset in (0..<Self.bytesPerLimb).reversed() {
        encoded.append(UInt8(truncatingIfNeeded: value >> (offset * UInt8.bitWidth)))
      }
    }
    return encoded
  }

  /// True when the bit at `index` is set, counting from the least
  /// significant bit; out-of-range indices read as clear.
  internal func bit(at index: Int) -> Bool {
    guard index >= 0, index < Self.bitCount else { return false }
    return (limbs[index / Self.limbBits] >> (index % Self.limbBits)) & 1 == 1
  }

  /// The value doubled modulo 2^384, with the bit that left the window.
  internal func shiftedLeftOne() -> (value: Self, carry: UInt64) {
    var out = Self()
    var carry: UInt64 = 0
    for index in out.limbs.indices {
      out.limbs[index] = (limbs[index] << 1) | carry
      carry = limbs[index] >> (Self.limbBits - 1)
    }
    return (out, carry)
  }

  /// The value halved, with `carryIn` shifted into the most significant
  /// bit.
  ///
  /// The caller supplies the carry that a preceding addition pushed out of
  /// the window, so a 385-bit intermediate can be halved without widening
  /// the type.
  internal func shiftedRightOne(carryIn: UInt64) -> Self {
    var out = Self()
    var carry = carryIn & 1
    for index in out.limbs.indices.reversed() {
      let next = limbs[index] & 1
      out.limbs[index] = (limbs[index] >> 1) | (carry << (Self.limbBits - 1))
      carry = next
    }
    return out
  }
}
