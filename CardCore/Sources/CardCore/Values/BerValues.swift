// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The encoding rules a travel document's files are written under.
internal enum BerValues {
  /// The bit set in a length octet when the length itself follows in
  /// further octets.
  internal static let longFormFlag: UInt8 = 0x80

  /// The remaining bits of that octet, which count those octets.
  internal static let longFormCountMask: UInt8 = 0x7F

  /// Travel document content lengths are bounded to an unsigned 32-bit value.
  internal static let longFormMaximumOctets = MemoryLayout<UInt32>.size
}

extension IcaoTlv {
  /// Complete identifiers from ICAO Doc 9303-10 sections 4.7.1, 4.7.2 and 4.7.7.
  ///
  /// The identifier includes the class and constructed bit.
  internal enum Tag: UInt16 {
    case biometricGroup = 0x7F61
    case biometricTemplate = 0x7F60
    case count = 0x02
    case dataGroup1 = 0x61
    case displayedSignature = 0x5F43
    case firstHeader = 0xA1
    case machineReadableZone = 0x5F1F
    case portraitGroup = 0x75
    case primitiveBlock = 0x5F2E
    case signatureGroup = 0x67
  }
}
