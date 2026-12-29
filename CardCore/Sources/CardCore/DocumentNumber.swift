// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A validated Estonian eID printed document number (`XX9999999`).
///
/// The plastic card prints a nine-character document number independently of
/// the chip serial: two uppercase ASCII letters followed by seven ASCII digits
/// (GED24035 section 9 PD7; ID1 Developer Guide 2025 section 6.1). EstEID 2025
/// stores it as plain ASCII in `DF.DD / EF.5007`; EstEID 2018 stores it as a
/// DER TLV (tag `04` OCTET STRING on Cosmo v8, tag `5A` `[APPLICATION 26]` on
/// Cosmo X) in `MF / EF.D003`.
public struct DocumentNumber: Equatable, Hashable, Sendable {
  /// Exact character count of `XX9999999`.
  public static let characterCount = EstonianEidValues.documentNumberCharacterCount

  /// Read cap for plain-ASCII `EF.5007`: one byte past a valid number.
  internal static let probeReadCap = characterCount + 1

  /// Uppercase ASCII letters.
  private static let asciiUppercase = UInt8(ascii: "A")...UInt8(ascii: "Z")

  /// ASCII decimal digits.
  private static let asciiDigits = UInt8(ascii: "0")...UInt8(ascii: "9")

  /// Length of the leading two-byte TLV header (tag + short-form length).
  private static let tlvHeaderLength = 2

  /// Both EF.D003 encodings hold exactly one short-form object.
  internal static let tlvByteCount = tlvHeaderLength + characterCount

  /// The validated printed document number.
  public let value: String

  /// Validates raw ASCII bytes from `EF.5007` against `XX9999999`.
  public init?(asciiBytes: Data) {
    guard
      asciiBytes.count == Self.characterCount,
      asciiBytes.prefix(EstonianEidValues.documentNumberLetterPrefixCount).allSatisfy({ byte in
        Self.asciiUppercase.contains(byte)
      }),
      asciiBytes.dropFirst(EstonianEidValues.documentNumberLetterPrefixCount).allSatisfy({ byte in
        Self.asciiDigits.contains(byte)
      }),
      let text = String(bytes: asciiBytes, encoding: .ascii)
    else {
      return nil
    }
    self.value = text
  }

  /// Validates one DER TLV from `EF.D003` (tag `04` or `5A`, short-form length)
  /// and checks its payload against `XX9999999`.
  public init?(tlvBytes: Data) {
    guard tlvBytes.count == Self.tlvByteCount,
      let records = try? DerTlvRecord.canonicalSequence(in: tlvBytes),
      let record = records.first, records.count == 1,
      record.tag == DerValues.tagOctetString
        || record.tag == EstonianEidValues.documentNumberTagApplication26
    else { return nil }
    self.init(asciiBytes: record.value)
  }
}
