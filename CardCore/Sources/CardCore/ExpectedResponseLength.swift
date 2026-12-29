// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The expected response length (Le) of a short APDU: 1-256 bytes,
/// where 256 encodes as the byte `00` on the wire.
public struct ExpectedResponseLength: Equatable, Sendable {
  /// One byte represents each short Le from one to the full range.
  ///
  /// ISO/IEC 7816-4:2020 section 5.2 maps the zero encoding to the maximum.
  public static let maximum = Int(UInt8.max) + 1

  /// The validated byte count.
  public let count: Int

  /// The wire encoding of Le.
  internal var encodedByte: UInt8 {
    if count == Self.maximum {
      return Iso7816Values.expectedLengthMaximumEncoding
    }
    return UInt8(count)
  }

  /// Refuses zero and anything beyond the short-form maximum.
  public init?(count: Int) {
    guard count >= 1, count <= Self.maximum else { return nil }
    self.count = count
  }
}
