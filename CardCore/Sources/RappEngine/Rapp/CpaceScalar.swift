// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A nonzero scalar sampled for a single RAPP pairing (section 6.1.1, Option B).
internal final class CpaceScalar {
  /// RFC 9496 section 4, l = 2^252 + 27742317777372353535851937790883648493.
  private static let groupOrder: StaticBigInt =
    7_237_005_577_332_262_213_973_186_563_042_994_240_857_116_359_379_907_606_001_950_938_285_454_250_989

  /// RFC 9496 section 4.4 serializes a scalar in 32 octets.
  private static let scalarByteCount = 32

  /// Both operands of the reduction are big-endian for magnitude comparisons.
  private static let order = Data(
    (0..<scalarByteCount).reversed().map { groupOrder.littleEndianByte(at: $0) })

  private var magnitude = Data(repeating: 0, count: CpaceScalar.scalarByteCount)

  /// Read a little-endian wide random input, including a nonzero-start slice.
  internal init(randomBytes: Data) throws {
    guard randomBytes.count == RappCpaceConstants.wideScalarSize else {
      throw RappCpaceError.invalidScalar
    }
    var scratch = Data(repeating: 0, count: Self.scalarByteCount)
    defer { scratch.resetBytes(in: scratch.indices) }
    for byte in randomBytes.reversed() {
      for bit in (0..<UInt8.bitWidth).reversed() {
        appendBit((byte >> bit) & 1, scratch: &scratch)
      }
    }
    var nonZero: UInt8 = 0
    for byte in magnitude {
      nonZero |= byte
    }
    guard ConstantTimeChoice.isNonZero(UInt64(nonZero)).isTrue else {
      throw RappCpaceError.invalidScalar
    }
  }

  /// Constant-time double-and-always-add from the most significant bit.
  internal func multiplied(by point: RistrettoPoint) -> RistrettoPoint {
    var result = RistrettoPoint.identity
    for byte in magnitude {
      for bit in (0..<UInt8.bitWidth).reversed() {
        let doubled = result.double()
        let added = doubled + point
        let bitSet = ConstantTimeChoice(bit: (byte >> bit) & 1)
        result = RistrettoPoint.select(added, doubled, when: bitSet)
      }
    }
    return result
  }

  /// Constant-time shift-and-reduce: the remainder before each bit is below l,
  /// so one conditional subtraction suffices without branching on scalar bits.
  private func appendBit(_ bit: UInt8, scratch: inout Data) {
    var carry = bit
    for index in magnitude.indices.reversed() {
      let value = magnitude[index]
      magnitude[index] = (value << 1) | carry
      carry = value >> (UInt8.bitWidth - 1)
    }
    var borrow: UInt16 = 0
    for index in magnitude.indices.reversed() {
      let difference = UInt16(magnitude[index]) &- UInt16(Self.order[index]) &- borrow
      scratch[index] = UInt8(truncatingIfNeeded: difference)
      borrow = (difference >> UInt8.bitWidth) & 1
    }
    let shouldSubtract = ConstantTimeChoice(bit: carry) | !ConstantTimeChoice(bit: UInt8(borrow))
    for index in magnitude.indices {
      magnitude[index] = shouldSubtract.select(scratch[index], magnitude[index])
    }
  }

  deinit {
    magnitude.resetBytes(in: magnitude.indices)
  }
}
