// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// DER for the same synthetic card in short and padded TokenInfo layouts.
internal struct TokenInfoFixture {
  /// READ BINARY length from the independent iPhone serial measurement
  /// in Documentation/design/nfc-reads.md, "Display, recognition and authorization".
  internal static let observedReadLength = 32

  internal static let version = DerEncoder.integer(.zero)
  internal static let negativeVersion = DerEncoder.tlv(DerValues.tagInteger, Data([UInt8.max]))

  /// A trailing label forces a long-form outer length.
  ///
  /// The label has no bearing on the identity of this card.
  internal static let label = DerEncoder.tlv(
    DerValues.tagUtf8String, Data(repeating: UInt8(ascii: "x"), count: DerValues.shortFormMaximum))

  internal let chip: ChipSerial

  internal var serialField: Data { DerEncoder.octetString(Data(chip.value.utf8)) }
  internal var minimal: Data { DerEncoder.sequence([Self.version, serialField]) }
  internal var full: Data { DerEncoder.sequence([Self.version, serialField, Self.label]) }

  internal init() throws {
    let card = VirtualIDCard.Scenario.registeredNearField.snapshot.card
    chip = try #require(card.chipSerial)
  }

  /// A deliberately non-minimal encoding of a short length.
  internal static func expandedLength(of object: Data) -> Data {
    let count = UInt8(MemoryLayout<UInt8>.size)
    return object.prefix(1) + Data([DerValues.longFormMask | count]) + object.dropFirst()
  }
}
