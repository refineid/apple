// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Travel-document (ICAO Doc 9303) idempotent command APDUs.
extension CommandApdu {
  /// The registered citizen-card read always expects a protected reply.
  internal static var tokenInfoWindow: Self? {
    guard let file = ShortFileIdentifier(value: FineidValues.shortIdTokenInfo),
      let length = ExpectedResponseLength(count: TokenInfoFile.serialWindow)
    else { return nil }
    return .readBinary(shortFile: file, offset: .zero, expectedLength: length)
  }

  /// READ BINARY addressed by short file identifier: `00 B0 (80|SFI) offset Le`
  /// (ISO/IEC 7816-4 section 11.2.3).
  ///
  /// The offset is an eight-bit `UInt8`, so it cannot carry into P1's SFI bits.
  public static func readBinary(
    shortFile: ShortFileIdentifier,
    offset: UInt8,
    expectedLength: ExpectedResponseLength
  ) -> Self {
    Self(
      encoded: Data([
        Iso7816Values.classInterindustry,
        Iso7816Values.insReadBinary,
        TravelDocumentValues.readBinaryShortFileFlag | shortFile.value,
        offset,
        expectedLength.encodedByte,
      ])
    )
  }

  /// Active Authentication `INTERNAL AUTHENTICATE`: `00 88 00 00 08 <challenge> 00`
  /// (ICAO Doc 9303 Part 11 section 6.1).
  public static func activeAuthenticationChallenge(_ challenge: Data) -> Self? {
    guard challenge.count == TravelDocumentValues.activeAuthenticationChallengeLength else {
      return nil
    }
    var bytes: [UInt8] = [
      Iso7816Values.classInterindustry,
      TravelDocumentValues.insInternalAuthenticate,
      0,
      0,
      UInt8(challenge.count),
    ]
    bytes.append(contentsOf: challenge)
    bytes.append(Iso7816Values.expectedLengthMaximumEncoding)
    return Self(encoded: Data(bytes))
  }
}
