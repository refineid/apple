// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Historical bytes using COMPACT-TLV (ISO/IEC 7816-4 section 8).
internal enum CompactHistory {
  /// COMPACT-TLV tag numbers from ISO/IEC 7816-4 section 8.
  internal enum Tag: UInt8 {
    case country = 0x01
    case service = 0x03
    case issuerData = 0x05
    case preIssuing = 0x06
    case status = 0x08

    /// A COMPACT-TLV header combines two nibbles (ISO/IEC 7816-4).
    internal static let lengthMask: UInt8 = 0x0F
    internal static let tagShift = lengthMask.nonzeroBitCount
  }

  /// The payload determines both tag and length for every reference object.
  internal enum Field {
    case country(UInt16)
    case issuerData(String)
    case legacyPreIssuing(UInt16)
    case multiApp(FineidPreIssuingData)
    case organizationPreIssuing(UInt32)
    case service(UInt8)
    case status(UInt16)

    internal var encoded: [UInt8] {
      let tag: Tag
      let payload: [UInt8]
      switch self {
      case .country(let code):
        tag = .country
        payload = code.transmittedOctets
      case .issuerData(let marker):
        tag = .issuerData
        payload = Array(marker.utf8)
      case .legacyPreIssuing(let identifier):
        tag = .preIssuing
        payload = identifier.transmittedOctets
      case .multiApp(let identifier):
        tag = .preIssuing
        payload = identifier.octets
      case .organizationPreIssuing(let identifier):
        tag = .preIssuing
        payload = identifier.transmittedOctets
      case .service(let services):
        tag = .service
        payload = [services]
      case .status(let status):
        tag = .status
        payload = status.transmittedOctets
      }
      precondition(payload.count <= Int(Tag.lengthMask))
      return [(tag.rawValue << Tag.tagShift) | UInt8(payload.count)] + payload
    }
  }

  /// Category indicators specify how the status is framed.
  internal static let statusAtEnd: UInt8 = 0x00
  internal static let statusInField: UInt8 = 0x80
}

extension FixedWidthInteger {
  /// Multi-octet reference fields are transmitted most significant octet first.
  internal var transmittedOctets: [UInt8] {
    withUnsafeBytes(of: bigEndian) { Array($0) }
  }
}
