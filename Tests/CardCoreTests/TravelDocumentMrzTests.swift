// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import CardCore

/// Tests for TD1/TD3 MRZ parsing, `MrzAccessKey` validation, and `EF.SOD`
/// data-group hash verification.
@Suite
internal struct TravelDocumentMrzTests {
  /// Builds a minimal valid `EF.SOD` encoding the supplied `(group, hash)` entries.
  internal static func buildSod(hashes: [(UInt8, Data)]) -> Data {
    let sha256Oid = DerEncoder.objectIdentifier("2.16.840.1.101.3.4.2.1")
    let hashAlg = DerEncoder.sequence([sha256Oid, DerEncoder.null()])
    let entries = hashes.map { num, digest in
      DerEncoder.sequence([
        DerEncoder.tlv(0x02, Data([num])),
        DerEncoder.octetString(digest),
      ])
    }
    let lds = DerEncoder.sequence([
      DerEncoder.tlv(0x02, Data([0x00])),
      hashAlg,
      DerEncoder.sequence(entries),
    ])
    let encap = DerEncoder.sequence([
      DerEncoder.objectIdentifier("2.23.136.1.1.1"),
      DerEncoder.tlv(0xA0, DerEncoder.octetString(lds)),
    ])
    let signedData = DerEncoder.sequence([
      DerEncoder.tlv(0x02, Data([0x03])),
      DerEncoder.setOf([hashAlg]),
      encap,
      DerEncoder.setOf([]),
    ])
    let contentInfo = DerEncoder.sequence([
      DerEncoder.objectIdentifier("1.2.840.113549.1.7.2"),
      DerEncoder.tlv(0xA0, signedData),
    ])
    return DerEncoder.tlv(0x77, contentInfo)
  }

  /// Synthetic ICAO Doc 9303 Part 4 TD3 worked example assembled from parts.
  internal static func sampleTd3Mrz() -> String {
    let line1 = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
    let docField = "L898902C36"
    let nationality = "UTO"
    let birthField = "7408122"
    let sex = "F"
    let expiryField = "1204159"
    let optionalField = "ZE184226B<<<<<1"
    let composite = "0"
    return line1 + docField + nationality + birthField + sex + expiryField + optionalField
      + composite
  }

  /// Synthetic ICAO Doc 9303 Part 5 TD1 worked example assembled from parts.
  internal static func sampleTd1Mrz() -> String {
    let line1 = "I<UTOD231458907<<<<<<<<<<<<<<<"
    let birthField = "7408122"
    let sex = "F"
    let expiryField = "1204159"
    let nationality = "UTO"
    let optional2 = "<<<<<<<<<<<"
    let composite = "6"
    let line3 = "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
    return line1 + birthField + sex + expiryField + nationality + optional2 + composite + line3
  }

  /// Assembles a valid check-digit-verified 88-byte TD3 MRZ from fields.
  internal static func buildTd3(
    country: String,
    docNumber: String,
    birth: String,
    expiry: String,
    optional: String
  ) -> String {
    let line1 = ("P<" + country + "TEST<<PERSON").padding(
      toLength: 44, withPad: "<", startingAt: 0)
    let docPadded = docNumber.padding(toLength: 9, withPad: "<", startingAt: 0)
    let optPadded = optional.padding(toLength: 14, withPad: "<", startingAt: 0)
    let docCd = Self.mrzCheckDigit(docPadded)
    let birthCd = Self.mrzCheckDigit(birth)
    let expiryCd = Self.mrzCheckDigit(expiry)
    let optCd = Self.mrzCheckDigit(optPadded)
    let composite = docPadded + docCd + birth + birthCd + expiry + expiryCd + optPadded + optCd
    let compositeCd = Self.mrzCheckDigit(composite)
    return line1 + docPadded + docCd + country + birth + birthCd + "M" + expiry + expiryCd
      + optPadded + optCd + compositeCd
  }

  private static func mrzCheckDigit(_ text: String) -> String {
    // Dynamic fixtures use the field encoder. The worked TD1/TD3 records
    // above and the per-position tests supply independent check digits.
    guard let digit = MrzAccessKey.checkDigitByte(for: Data(text.utf8)) else {
      preconditionFailure("Invalid fixture alphabet")
    }
    return String(Unicode.Scalar(digit))
  }

  @Test
  internal func parsesValidTd3PassportMrz() throws {
    let mrz = try #require(TravelDocumentMrz(rawMrz: Self.sampleTd3Mrz()))
    #expect(mrz.format == .td3)
    #expect(mrz.documentType == "P")
    #expect(mrz.issuingCountry == "UTO")
    #expect(mrz.documentNumber == "L898902C3")
    #expect(mrz.nationality == "UTO")
    #expect(mrz.surname == "ERIKSSON")
    #expect(mrz.givenNames == "ANNA MARIA")
    #expect(mrz.dateOfBirth == "740812")
    #expect(mrz.sex == .female)
    #expect(mrz.dateOfExpiry == "120415")
    #expect(mrz.optionalData == "ZE184226B")
    #expect(Mirror(reflecting: mrz).children.isEmpty)
  }

  @Test
  internal func parsesValidTd1CardMrz() throws {
    let mrz = try #require(TravelDocumentMrz(rawMrz: Self.sampleTd1Mrz()))
    #expect(mrz.format == .td1)
    #expect(mrz.documentType == "I")
    #expect(mrz.issuingCountry == "UTO")
    #expect(mrz.documentNumber == "D23145890")
    #expect(mrz.nationality == "UTO")
    #expect(mrz.surname == "ERIKSSON")
    #expect(mrz.givenNames == "ANNA MARIA")
    #expect(mrz.dateOfBirth == "740812")
    #expect(mrz.sex == .female)
    #expect(mrz.dateOfExpiry == "120415")
    #expect(mrz.optionalData == nil)
  }

  @Test
  internal func rejectsCorruptedMrzCheckDigitsAndShapes() {
    var corrupted = Array(Self.sampleTd3Mrz())
    corrupted[53] = "0"
    #expect(TravelDocumentMrz(rawMrz: String(corrupted)) == nil)

    var corruptedTd1 = Array(Self.sampleTd1Mrz())
    corruptedTd1[59] = "9"
    #expect(TravelDocumentMrz(rawMrz: String(corruptedTd1)) == nil)

    #expect(TravelDocumentMrz(rawMrz: "SHORT") == nil)
  }

  @Test
  internal func checkDigitUsesTheFieldStartAndRejectsNonMrzCharacters() {
    // ICAO 9303 Part 3 section 4.9. Synthetic fields isolate each phase.
    for (field, digit) in [
      ("1", "7"), ("01", "3"), ("001", "1"), ("0001", "7"),
      ("<A1", "1"), ("Z", "5"),
    ] {
      let slice = Data(("!" + field).utf8).dropFirst()
      #expect(MrzAccessKey.checkDigitByte(for: slice) == digit.utf8.first)
    }
    for text in ["!", "0_0", "a", "1 2"] {
      let digit: UInt8? = MrzAccessKey.checkDigitByte(for: Data(text.utf8))
      #expect(digit == nil)
    }
  }

  @Test
  internal func mrzAccessKeyValidatesAndHidesFields() throws {
    let key = try #require(
      MrzAccessKey(
        documentNumber: "l898902c",
        dateOfBirth: "690806",
        dateOfExpiry: "940623"
      )
    )
    #expect(Mirror(reflecting: key).children.isEmpty)
    _ = PacePassword(mrzAccessKey: key)

    #expect(MrzAccessKey(documentNumber: "", dateOfBirth: "690806", dateOfExpiry: "940623") == nil)
    #expect(
      MrzAccessKey(
        documentNumber: "1234567890",
        dateOfBirth: "690806",
        dateOfExpiry: "940623"
      ) == nil
    )
    #expect(
      MrzAccessKey(documentNumber: "L898902C", dateOfBirth: "6908", dateOfExpiry: "940623") == nil
    )
    #expect(
      MrzAccessKey(documentNumber: "L898902C", dateOfBirth: "690806", dateOfExpiry: "94062A") == nil
    )
  }

  @Test
  internal func sodIntegrityDetectsMatchingAndTamperedDataGroups() throws {
    let dg1 = Data([0x61, 0x04, 0x5F, 0x1F, 0x01, 0x41])
    let dg2 = Data([0x75, 0x03, 0x01, 0x02, 0x03])
    let dg1Hash = Data(SHA256.hash(data: dg1))
    let dg2Hash = Data(SHA256.hash(data: dg2))
    let sod = try #require(
      SecurityObjectFile(bytes: Self.buildSod(hashes: [(1, dg1Hash), (2, dg2Hash)])))

    let valid = TravelDocumentIntegrity.verify(
      securityObject: sod,
      dataGroups: [(.dg2, dg2), (.dg1, dg1)]
    )
    #expect(valid.allMatched)
    #expect(valid.matchedGroups == [.dg1, .dg2])
    #expect(valid.mismatchedGroups.isEmpty)

    var tamperedDg2 = dg2
    tamperedDg2[tamperedDg2.count - 1] ^= 0xFF
    let invalid = TravelDocumentIntegrity.verify(
      securityObject: sod,
      dataGroups: [(.dg1, dg1), (.dg2, tamperedDg2)]
    )
    #expect(!invalid.allMatched)
    #expect(invalid.matchedGroups == [.dg1])
    #expect(invalid.mismatchedGroups == [.dg2])
  }

  @Test
  internal func resolvesDatesAndFormatsFinnishHetu() throws {
    let ref2026 = try #require(
      Calendar(identifier: .gregorian).date(from: DateComponents(year: 2_026, month: 12, day: 19))
    )

    // 1950s Finnish passport TD3 with '<' separator in HETU optional field.
    let fin1950 = try #require(
      TravelDocumentMrz(
        rawMrz: Self.buildTd3(
          country: "FIN",
          docNumber: "AA0123456",
          birth: "501231",
          expiry: "310512",
          optional: "311250<0130"
        )
      )
    )
    let birth1950 = try #require(fin1950.resolvedDateOfBirth(referenceDate: ref2026))
    let birth1950Parts = Calendar(identifier: .gregorian).dateComponents(
      [.year, .month, .day], from: birth1950)
    #expect(birth1950Parts.year == 1_950)
    #expect(birth1950Parts.month == 12)
    #expect(birth1950Parts.day == 31)
    let expiry2031 = try #require(fin1950.resolvedDateOfExpiry())
    let expiryParts = Calendar(identifier: .gregorian).dateComponents(
      [.year, .month, .day], from: expiry2031)
    #expect(expiryParts.year == 2_031)
    #expect(expiryParts.month == 5)
    #expect(expiryParts.day == 12)
    #expect(fin1950.formattedPersonalNumber(referenceDate: ref2026) == "311250" + "-" + "0130")

    // Either century is possible. Keep the date estimate but withhold the number.
    let fin2005 = try #require(
      TravelDocumentMrz(
        rawMrz: Self.buildTd3(
          country: "FIN",
          docNumber: "BB0123456",
          birth: "050101",
          expiry: "350101",
          optional: "010105" + "<" + "0135"
        )
      )
    )
    let birth2005 = try #require(fin2005.resolvedDateOfBirth(referenceDate: ref2026))
    #expect(Calendar(identifier: .gregorian).component(.year, from: birth2005) == 2_005)
    #expect(fin2005.formattedPersonalNumber(referenceDate: ref2026) == nil)

    // Optional data from a different profile is not a personal number.
    let uto = try #require(TravelDocumentMrz(rawMrz: Self.sampleTd3Mrz()))
    #expect(uto.formattedPersonalNumber(referenceDate: ref2026) == nil)
  }
}
