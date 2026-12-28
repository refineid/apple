// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Byte values that identify an image encoding.
internal enum ImageValues {
  /// Every JPEG marker opens with this byte (ITU-T T.81 B.1.1.3).
  internal static let markerIntroducer: UInt8 = 0xFF

  /// The start-of-image marker's own byte.
  internal static let startOfImage: UInt8 = 0xD8

  /// JPEG end-of-image and JPEG 2000 end-of-codestream.
  internal static let endMarker: UInt8 = 0xD9

  /// Restart markers have no payload.
  internal static let restartMarkers: ClosedRange<UInt8> = 0xD0...0xD7

  /// ICAO 9303-10 biometric information group, template and data blocks.
  internal static let portraitTag: UInt8 = 0x75
  internal static let biometricGroup = Data([0x7F, 0x61])
  internal static let biometricTemplate = Data([0x7F, 0x60])
  internal static let firstHeader = Data([0xA1])
  internal static let primitiveBlock = Data([0x5F, 0x2E])
}
