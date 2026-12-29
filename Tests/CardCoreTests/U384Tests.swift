// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct U384Tests {
  /// The width of a brainpoolP384r1 coordinate in RFC 5639 section 3.6.
  private static let coordinateBits = 384
  private static let coordinateBytes = coordinateBits / UInt8.bitWidth

  /// A different byte at every position exposes swapped limbs and partial words.
  private static let fullWidth = Data("abcdefghABCDEFGHijklmnopIJKLMNOPqrstuvwxQRSTUVWX".utf8)

  /// ASCII "ABCDEFGH" as one big-endian word.
  private static let asciiWord: UInt64 = 0x4142_4344_4546_4748

  @Test
  internal func inlineStorageAndEncodingHaveThePublishedWidth() {
    #expect(U384.bitCount == Self.coordinateBits)
    #expect(U384.byteCount == Self.coordinateBytes)
    #expect(U384.limbCount == Self.coordinateBits / UInt64.bitWidth)
    #expect(MemoryLayout<U384>.size == Self.coordinateBytes)
    #expect(U384(bigEndianBytes: Self.fullWidth + Data([0])) == nil)
  }

  @Test
  internal func everyShortEncodingIsLeftPaddedIncludingDataSlices() throws {
    try #require(Self.fullWidth.count == Self.coordinateBytes)
    for count in 0...Self.coordinateBytes {
      let suffix = Self.fullWidth.suffix(count)
      let value = try #require(U384(bigEndianBytes: suffix))
      let padding = Data(repeating: 0, count: Self.coordinateBytes - count)
      #expect(value.bigEndianBytes() == padding + suffix)
    }
  }

  @Test
  internal func theLeastSignificantWordEndsTheEncoding() throws {
    let bytes = Data("ABCDEFGH".utf8)
    let padding = Data(repeating: 0, count: Self.coordinateBytes - bytes.count)
    let value = U384(Self.asciiWord)
    #expect(value.bigEndianBytes() == padding + bytes)
    #expect(try #require(U384(bigEndianBytes: bytes)) == value)
  }
}
