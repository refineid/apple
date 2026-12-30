// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Byte values that identify an image encoding.
internal enum ImageValues {
  /// JPEG 2000 marker words, ITU-T T.800 Annex A, table A.2.
  internal enum Codestream {
    internal static let start: UInt16 = 0xFF4F
    internal static let size: UInt16 = 0xFF51
    internal static let codingStyle: UInt16 = 0xFF52
    internal static let quantization: UInt16 = 0xFF5C
    internal static let tile: UInt16 = 0xFF90
    internal static let packet: UInt16 = 0xFF91
    internal static let data: UInt16 = 0xFF93
    internal static let end: UInt16 = 0xFFD9

    /// A.5.1 SIZ payload, excluding Lsiz.
    ///
    /// Csiz ends the fixed fields.
    internal static let fixedSizeBytes = 36
    internal static let bytesPerComponent = 3

    /// A.4.2 SOT payload contains Isot, Psot, TPsot and TNsot.
    internal static let tileHeaderBytes = 8
  }

  /// Every JPEG marker opens with this byte (ITU-T T.81 B.1.1.3).
  internal static let markerIntroducer: UInt8 = 0xFF

  /// The start-of-image marker's own byte.
  internal static let startOfImage: UInt8 = 0xD8

  /// Start of scan, ITU-T T.81 table B.1.
  internal static let startOfScan: UInt8 = 0xDA

  /// ITU-T T.81 B.1.1.2 byte stuffing after FF in compressed data.
  internal static let stuffedZero: UInt8 = 0

  /// ITU-T T.81 B.2.3, table B.3.
  ///
  /// Ns, component selectors and Ss, Se, Ah/Al.
  internal static let scanComponents = 1...4
  internal static let scanFixedBytes = 4
  internal static let scanBytesPerComponent = 2

  /// JP2 signature box and contiguous codestream box, ITU-T T.800 Annex I.
  internal static let signatureBox = Data("jP  ".utf8)
  internal static let codeBox = Data("jp2c".utf8)

  /// The signature payload detects newline conversion and loss of bit 7.
  private static let binaryGuard: UInt8 = 0x87
  internal static let signaturePayload =
    Data("\r\n".utf8) + Data([binaryGuard, UInt8(ascii: "\n")])

  /// JPEG end-of-image.
  internal static let endMarker: UInt8 = 0xD9

  /// Restart markers have no payload.
  internal static let restartMarkers: ClosedRange<UInt8> = 0xD0...0xD7
}
