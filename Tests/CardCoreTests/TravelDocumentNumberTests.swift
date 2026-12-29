// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct TravelDocumentNumberTests {
  @Test
  internal func td1DocumentNumberContinuationIsNeverPersonalData() throws {
    let line1 = "I<FINABCD12345<672<<<<<<<<<<<<"
    let line3 = "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
    let empty = try #require(
      TravelDocumentMrz(rawMrz: line1 + "5012310M3105124FIN<<<<<<<<<<<8" + line3))
    #expect(empty.documentNumber == "ABCD1234567")
    #expect(empty.optionalData == nil)
    #expect(empty.formattedPersonalNumber() == nil)
    let second = try #require(
      TravelDocumentMrz(rawMrz: line1 + "5012310M3105124FIN311250<01304" + line3))
    #expect(second.documentNumber == "ABCD1234567")
    #expect(second.optionalData == "311250<0130")
    let reference = try #require(
      Calendar(identifier: .gregorian).date(from: DateComponents(year: 2_026)))
    #expect(second.formattedPersonalNumber(referenceDate: reference) == "311250-0130")

    // All three have valid composite check digits.
    for lines in [
      "I<FINABCD12345<673<<<<<<<<<<<<" + "5012310M3105124FIN<<<<<<<<<<<5",
      "I<FINABCD12345<<<<<<<<<<<<<<<<" + "5012310M3105124FIN<<<<<<<<<<<9",
      "I<FINABCD12345<9<<<<<<<<<<<<<<" + "5012310M3105124FIN<<<<<<<<<<<6",
    ] {
      #expect(TravelDocumentMrz(rawMrz: lines + line3) == nil)
    }
  }

  @Test
  internal func conflictingPersonalNumbersAreOmitted() throws {
    let mrz = try #require(
      TravelDocumentMrz(
        rawMrz: "I<FINABCD123459311250<0130<<<<" + "5012310M3105124FIN311250<01412"
          + "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"))
    #expect(mrz.formattedPersonalNumber() == nil)
  }

  @Test
  internal func onlyValidIssuerSpecificNumbersCanResolveBirthYears() throws {
    let calendar = Calendar(identifier: .gregorian)
    let reference = try #require(calendar.date(from: DateComponents(year: 2_026)))
    for (country, optional) in [
      ("FIN", "311250A0130"),  // Future marker
      ("FIN", "311250G0130"),  // Unknown marker
      ("FIN", "311250<0131"),  // Wrong checksum
      ("FIN", "301250<013B"),  // Different birth date
      ("FIN", "311250<001L"),  // Individual number too small
      ("FIN", "311250<900L"),  // Individual number too large
      ("FIN", "311250<0130A"),  // Additional unrelated data
      ("UTO", "311250<0130"),  // Different issuer
    ] {
      let raw = TravelDocumentMrzTests.buildTd3(
        country: country, docNumber: "BB0123456", birth: "501231", expiry: "310512",
        optional: optional)
      let mrz = try #require(TravelDocumentMrz(rawMrz: raw))
      #expect(mrz.formattedPersonalNumber(referenceDate: reference) == nil)
      let birth = try #require(mrz.resolvedDateOfBirth(referenceDate: reference))
      #expect(calendar.component(.year, from: birth) == 1_950)
    }
  }

  @Test
  internal func todayIsTheLatestPossibleBirthDate() throws {
    let calendar = Calendar(identifier: .gregorian)
    let before = try #require(
      calendar.date(from: DateComponents(year: 2_026, month: 12, day: 30)))
    let today = try #require(
      calendar.date(from: DateComponents(year: 2_026, month: 12, day: 31)))
    let earlier = try #require(
      calendar.date(from: DateComponents(year: 1_926, month: 12, day: 31)))
    let examples: [(String, (before: String?, today: String?))] = [
      ("311226<013T", ("311226-013T", nil)),
      ("311226A013T", (nil, "311226A013T")),
      ("", (nil, nil)),
    ]
    for (field, numbers) in examples {
      let raw = TravelDocumentMrzTests.buildTd3(
        country: "FIN", docNumber: "BB0123456", birth: "261231", expiry: "310512",
        optional: field)
      let firstRead = try #require(TravelDocumentMrz(rawMrz: raw, referenceDate: before))
      let nextRead = try #require(TravelDocumentMrz(rawMrz: raw, referenceDate: today))
      #expect(firstRead == nextRead)
      #expect(firstRead.resolvedDateOfBirth() == earlier)
      #expect(nextRead.resolvedDateOfBirth() == today)
      #expect(firstRead.formattedPersonalNumber() == numbers.before)
      #expect(nextRead.formattedPersonalNumber() == numbers.today)
    }
  }

  @Test
  internal func conflictingIdentifiersPreserveOnlyTheCenturyTheyAgreeOn() throws {
    let calendar = Calendar(identifier: .gregorian)
    let reference = try #require(calendar.date(from: DateComponents(year: 2_026)))
    for (line2, year) in [
      ("0501013M3105124FIN010105Y01460", 1_905),
      ("0501013M3105124FIN010105A01462", 2_005),
    ] {
      let raw = "I<FINABCD123459010105Y0135<<<<" + line2 + "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
      let mrz = try #require(TravelDocumentMrz(rawMrz: raw))
      #expect(mrz.formattedPersonalNumber(referenceDate: reference) == nil)
      let birth = try #require(mrz.resolvedDateOfBirth(referenceDate: reference))
      #expect(calendar.component(.year, from: birth) == year)
    }
  }

  @Test
  internal func ambiguousFillerDoesNotOverrideExplicitCentury() throws {
    let calendar = Calendar(identifier: .gregorian)
    let reference = try #require(calendar.date(from: DateComponents(year: 2_026)))
    let raw =
      "I<FINABCD123459010105Y0135<<<<" + "0501013M3105124FIN010105<01462"
      + "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
    let mrz = try #require(TravelDocumentMrz(rawMrz: raw))
    #expect(mrz.formattedPersonalNumber(referenceDate: reference) == "010105Y0135")
    let birth = try #require(mrz.resolvedDateOfBirth(referenceDate: reference))
    #expect(calendar.component(.year, from: birth) == 1_905)
  }
}
