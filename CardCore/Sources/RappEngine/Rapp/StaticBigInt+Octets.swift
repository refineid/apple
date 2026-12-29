// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

extension StaticBigInt {
  /// Read one octet of a published integer literal independent of the host word size.
  internal func littleEndianByte(at offset: Int) -> UInt8 {
    let (word, bit) = (offset * UInt8.bitWidth).quotientAndRemainder(dividingBy: UInt.bitWidth)
    return UInt8(truncatingIfNeeded: self[word] >> bit)
  }
}
