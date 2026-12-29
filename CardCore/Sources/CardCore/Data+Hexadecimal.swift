// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Base16 as defined by RFC 4648 section 8.
extension Data {
  /// One alphabet symbol represents four bits.
  private static let hexadecimalDigitBits = 4
  internal static let hexadecimalDigitsPerByte = UInt8.bitWidth / hexadecimalDigitBits

  internal var hexadecimal: String {
    map { String(format: "%02x", $0) }.joined()
  }

  /// Parse complete ASCII digit pairs, with no signs, prefixes or whitespace.
  internal init?(strictHexadecimal value: String) {
    let count = value.utf8.count
    guard count.isMultiple(of: Self.hexadecimalDigitsPerByte) else { return nil }
    var decoded = Data()
    decoded.reserveCapacity(count / Self.hexadecimalDigitsPerByte)
    var bytes = value.utf8.makeIterator()
    while let high = bytes.next() {
      guard let low = bytes.next(),
        let upper = Self.hexDigit(high), let lower = Self.hexDigit(low)
      else { return nil }
      decoded.append((upper << Self.hexadecimalDigitBits) | lower)
    }
    self = decoded
  }

  private static func hexDigit(_ byte: UInt8) -> UInt8? {
    let scalar = Unicode.Scalar(byte)
    guard scalar.isASCII, let digit = Character(scalar).hexDigitValue else { return nil }
    return UInt8(exactly: digit)
  }
}
