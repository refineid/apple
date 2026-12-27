// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Extracts what EF.TokenInfo says about the card.
///
/// PKCS#15 TokenInfo is `SEQUENCE { version INTEGER, serialNumber OCTET
/// STRING, manufacturerID Label OPTIONAL, label [0] Label OPTIONAL,
/// ... }`. Current-card printable ASCII is decoded; legacy binary/BCD
/// remains hexadecimal, matching the reference implementation.
///
/// The two optional strings after it are what the card calls itself, and
/// they are worth reading for one reason: a status screen that can say
/// which card is in the reader is telling the holder something only the
/// card knows, instead of the same "identity card recognized" for every
/// card ever made. Both are optional and neither is trusted for
/// anything: they are shown, never matched on.
public struct TokenInfoFile {
  private enum StoredSerialKey: CodingKey {
    case value
  }

  /// A reversible encoding that distinguishes identical display strings.
  private enum SerialNumber: Equatable, Sendable {
    case printable(ChipSerial)
    case packed(ChipSerial)

    var chip: ChipSerial {
      switch self {
      case .printable(let number), .packed(let number):
        number
      }
    }

    init?(octets: Data) {
      if octets.allSatisfy({ TokenInfoFile.printableAscii.contains($0) }) {
        guard let text = String(bytes: octets, encoding: .utf8),
          let number = ChipSerial(value: text)
        else { return nil }
        self = .printable(number)
      } else {
        guard let number = ChipSerial(value: TokenInfoFile.hexEncode(octets)) else { return nil }
        self = .packed(number)
      }
    }
  }

  /// Only a complete, validated serial can survive the card or storage boundary.
  ///
  /// A complete field preserves the distinction between ASCII and packed serials.
  internal struct SerialField: Codable, Equatable, Sendable, CustomReflectable {
    private let value: SerialNumber

    internal var chip: ChipSerial { value.chip }

    internal var customMirror: Mirror { Mirror(self, children: []) }

    private init?(octets: Data) {
      guard octets.count <= TokenInfoFile.serialWindow,
        let number = SerialNumber(octets: octets)
      else { return nil }
      value = number
    }

    internal init(from decoder: Decoder) throws {
      let record = try decoder.container(keyedBy: StoredSerialKey.self)
      let octets = try record.decode(Data.self, forKey: .value)
      guard let field = Self(octets: octets) else {
        throw DecodingError.dataCorruptedError(
          forKey: .value, in: record, debugDescription: "Invalid stored chip serial")
      }
      self = field
    }

    /// Require the entire declared object when a read reports EOF.
    internal init?(reply: ResponseApdu) {
      guard reply.payload.count <= TokenInfoFile.serialWindow else { return nil }
      switch reply.statusWord {
      case .success:
        break
      case .endOfFile:
        guard let total = DerObjectLength.total(of: reply.payload), total <= reply.payload.count
        else { return nil }
      default:
        return nil
      }
      self.init(unvalidatedTokenInfo: reply.payload)
    }

    /// Setup may have assembled a longer object after a short first window.
    internal init?(unvalidatedTokenInfo prefix: Data) {
      guard prefix.first == DerValues.tagSequence,
        let range = DerObjectLength.contentRange(of: prefix, encoding: .canonical),
        range.upperBound <= BinaryReadAssembler.maximumTotalLength
      else { return nil }

      // Only the two leading fields are needed. Never let a following file
      // or padding supply a serial byte missing from the declared sequence.
      let fields = Data(prefix.prefix(range.upperBound).dropFirst(range.lowerBound))
      var reader = DerReader(fields)
      guard let version = reader.next(), version.tag == DerValues.tagInteger,
        let number = reader.next(), number.tag == DerValues.tagOctetString,
        number.content.count <= TokenInfoFile.serialWindow
      else { return nil }

      // Re-encoding as unsigned also rejects a negative, a redundant sign
      // octet or a non-minimal length. Core accepts up to a UInt32 version.
      let magnitude = fields[version.content].drop { $0 == 0 }
      let octets = Data(fields[number.content])
      guard magnitude.count <= MemoryLayout<UInt32>.size,
        fields[version.raw] == DerEncoder.unsignedInteger(magnitude),
        fields[number.raw] == DerEncoder.octetString(octets)
      else { return nil }
      self.init(octets: octets)
    }

    /// Keep the stored schema and derive the chip again when decoding.
    internal func encode(to encoder: Encoder) throws {
      var record = encoder.container(keyedBy: StoredSerialKey.self)
      switch value {
      case .printable(let number):
        try record.encode(Data(number.value.utf8), forKey: .value)
      case .packed(let number):
        guard let bytes = Data(strictHexadecimal: number.value) else {
          throw EncodingError.invalidValue(
            self, .init(codingPath: encoder.codingPath, debugDescription: "Invalid packed serial"))
        }
        try record.encode(bytes, forKey: .value)
      }
    }
  }

  /// First READ BINARY length measured on FINEID.
  ///
  /// Longer layouts continue at this offset.
  /// See Documentation/design/nfc-reads.md, "Display, recognition and authorization".
  internal static let serialWindow = 32

  /// Current-card serials use this printable ASCII range.
  private static let printableAscii = UInt8(ascii: " ")...UInt8(ascii: "~")

  private static let hexDigits = Array("0123456789ABCDEF")

  private static let highNibbleShift = 4

  private static let hexDigitsPerByte = 2

  private static let minimumFieldCount = 2

  /// The rendered serial of a complete TokenInfo file, including legacy cards.
  public let serial: ChipSerial

  /// Validate the complete object before handing its serial to a caller.
  public init?(content: Data) {
    guard
      let outer = try? DerTlvRecord.sequence(in: content),
      let sequence = outer.first,
      sequence.tag == Iso7816Values.derSequenceTag,
      let fields = try? DerTlvRecord.sequence(in: sequence.value),
      let version = fields.first, version.tag == Iso7816Values.derIntegerTag,
      let number = fields.dropFirst().first, number.tag == Iso7816Values.derOctetStringTag,
      let field = SerialNumber(octets: number.value)
    else {
      return nil
    }
    serial = field.chip
  }

  /// What the card calls itself: its manufacturer and its label, as far
  /// as it offers them, or nil when it offers neither.
  ///
  /// Display only. A card is identified by what it can do and what its
  /// certificate says, never by a string it hands out about itself.
  public static func description(fromContent content: Data) -> String? {
    guard
      let outer = try? DerTlvRecord.sequence(in: content),
      let sequence = outer.first,
      sequence.tag == Iso7816Values.derSequenceTag,
      let fields = try? DerTlvRecord.sequence(in: sequence.value)
    else {
      return nil
    }
    let named = fields.dropFirst(Self.minimumFieldCount).compactMap { field -> String? in
      guard
        field.tag == Iso7816Values.derUtf8StringTag
          || field.tag == Iso7816Values.derContextLabelTag
      else {
        return nil
      }
      // Failable rather than lossy: a label that is not valid UTF-8 is
      // not a label, and a string of replacement characters on a status
      // screen is worse than no name at all.
      guard let text = String(bytes: field.value, encoding: .utf8) else { return nil }
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    guard !named.isEmpty else { return nil }
    return named.joined(separator: " ")
  }

  private static func hexEncode(_ data: Data) -> String {
    var rendered = ""
    rendered.reserveCapacity(data.count * Self.hexDigitsPerByte)
    for byte in data {
      rendered.append(Self.hexDigits[Int(byte) >> Self.highNibbleShift])
      rendered.append(Self.hexDigits[Int(byte) & Int(Iso7816Values.lowNibbleMask)])
    }
    return rendered
  }
}
