// Copyright 2026 Petri Koistinen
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
    for byte in randomBytes.reversed() {
      for bit in (0..<UInt8.bitWidth).reversed() {
        appendBit((byte >> bit) & 1)
      }
    }
    guard magnitude.contains(where: { $0 != 0 }) else {
      throw RappCpaceError.invalidScalar
    }
  }

  /// Process the scalar in place from the most significant bit.
  internal func multiplied(by point: RistrettoPoint) -> RistrettoPoint {
    var result = RistrettoPoint.identity
    for byte in magnitude {
      for bit in (0..<UInt8.bitWidth).reversed() {
        result = result.double()
        if (byte >> bit) & 1 == 1 { result += point }
      }
    }
    return result
  }

  /// The remainder before each bit is below l, so one subtraction suffices.
  private func appendBit(_ bit: UInt8) {
    var carry = bit
    for index in magnitude.indices.reversed() {
      let value = magnitude[index]
      magnitude[index] = (value << 1) | carry
      carry = value >> (UInt8.bitWidth - 1)
    }
    guard !magnitude.lexicographicallyPrecedes(Self.order) else { return }
    var borrow: UInt8 = 0
    for index in magnitude.indices.reversed() {
      let (partial, firstBorrow) = magnitude[index].subtractingReportingOverflow(Self.order[index])
      let (difference, secondBorrow) = partial.subtractingReportingOverflow(borrow)
      magnitude[index] = difference
      borrow = firstBorrow || secondBorrow ? 1 : 0
    }
  }

  deinit {
    magnitude.resetBytes(in: magnitude.indices)
  }
}
