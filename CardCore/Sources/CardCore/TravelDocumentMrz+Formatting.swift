// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Century-resolved calendar dates and Finnish personal identity code (HETU)
/// formatting derived from ``TravelDocumentMrz``.
extension TravelDocumentMrz {
  private struct TwoDigitDate {
    let year: Int
    let month: Int
    let day: Int
  }

  /// Finnish 1900s HETU century markers (classic `-` plus 2023+ letters).
  private static let finnish1900sMarkers: Set<Character> = ["-", "Y", "X", "W", "V", "U"]

  /// Finnish 2000s HETU century markers (classic `A` plus 2023+ letters).
  private static let finnish2000sMarkers: Set<Character> = ["A", "B", "C", "D", "E", "F"]

  private var isFinnishDocument: Bool {
    issuingCountry == TravelDocumentValues.finlandCountryCode
      || nationality == TravelDocumentValues.finlandCountryCode
  }

  private static func hetuDatePrefix(fromMrzDate yymmdd: String) -> String? {
    guard let parts = parseTwoDigitDate(yymmdd) else { return nil }
    return String(format: "%02d%02d%02d", parts.day, parts.month, parts.year)
  }

  private static func parseTwoDigitDate(_ yymmdd: String) -> TwoDigitDate? {
    guard yymmdd.count == TravelDocumentValues.mrzDateLength else { return nil }
    let monthStart = yymmdd.index(
      yymmdd.startIndex, offsetBy: TravelDocumentValues.mrzDatePartLength)
    let dayStart = yymmdd.index(monthStart, offsetBy: TravelDocumentValues.mrzDatePartLength)
    guard
      let year = Int(yymmdd[yymmdd.startIndex..<monthStart]),
      let month = Int(yymmdd[monthStart..<dayStart]),
      let day = Int(yymmdd[dayStart..<yymmdd.endIndex])
    else {
      return nil
    }
    return TwoDigitDate(year: year, month: month, day: day)
  }

  private static func gregorianDate(year: Int, month: Int, day: Int) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone.current
    var components = DateComponents()
    components.calendar = calendar
    components.year = year
    components.month = month
    components.day = day
    guard
      let date = calendar.date(from: components),
      calendar.component(.year, from: date) == year,
      calendar.component(.month, from: date) == month,
      calendar.component(.day, from: date) == day
    else {
      return nil
    }
    return date
  }

  /// Resolves the two-digit MRZ birth date (`YYMMDD`) into a calendar `Date`.
  ///
  /// Uses a Finnish HETU century marker when present; otherwise resolves the
  /// birth year to the most recent century not after `referenceDate`.
  public func resolvedDateOfBirth(referenceDate: Date = Date()) -> Date? {
    guard let parts = Self.parseTwoDigitDate(dateOfBirth) else { return nil }
    let year = resolvedBirthYear(twoDigitYear: parts.year, referenceDate: referenceDate)
    return Self.gregorianDate(year: year, month: parts.month, day: parts.day)
  }

  /// Resolves the two-digit MRZ expiry date (`YYMMDD`) into a calendar `Date`.
  ///
  /// Uses the 1980...2079 window (`>= 80` maps to `1900 + YY`, `< 80` maps to
  /// `2000 + YY`).
  public func resolvedDateOfExpiry() -> Date? {
    guard let parts = Self.parseTwoDigitDate(dateOfExpiry) else { return nil }
    let century =
      parts.year >= TravelDocumentValues.expiryCenturyPivotYear
      ? TravelDocumentValues.century1900
      : TravelDocumentValues.century2000
    return Self.gregorianDate(year: century + parts.year, month: parts.month, day: parts.day)
  }

  /// Formats ``optionalData`` for display, reconstructing the Finnish HETU
  /// century separator (`-`, `A`, or `+`) when a Finnish passport MRZ encodes
  /// it with the `<` filler character.
  public func formattedPersonalNumber(referenceDate: Date = Date()) -> String? {
    guard let raw = optionalData else { return nil }
    guard
      isFinnishDocument,
      raw.count == TravelDocumentValues.finnishHetuLength,
      let expectedPrefix = Self.hetuDatePrefix(fromMrzDate: dateOfBirth),
      raw.hasPrefix(expectedPrefix)
    else {
      return raw
    }
    let sepIndex = raw.index(
      raw.startIndex, offsetBy: TravelDocumentValues.finnishHetuSeparatorIndex)
    guard raw[sepIndex] == "<" else {
      return raw
    }
    guard let parts = Self.parseTwoDigitDate(dateOfBirth) else {
      return raw
    }
    let year = resolvedBirthYear(twoDigitYear: parts.year, referenceDate: referenceDate)
    let separator: Character
    if year >= TravelDocumentValues.century2000 {
      separator = "A"
    } else if year >= TravelDocumentValues.century1900 {
      separator = "-"
    } else {
      separator = "+"
    }
    var formatted = raw
    formatted.replaceSubrange(sepIndex...sepIndex, with: String(separator))
    return formatted
  }

  private func resolvedBirthYear(twoDigitYear: Int, referenceDate: Date) -> Int {
    if let explicitCentury = explicitFinnishBirthCentury() {
      return explicitCentury + twoDigitYear
    }
    let calendar = Calendar(identifier: .gregorian)
    let currentYear = calendar.component(.year, from: referenceDate)
    let candidate2000 = TravelDocumentValues.century2000 + twoDigitYear
    return candidate2000 <= currentYear
      ? candidate2000
      : TravelDocumentValues.century1900 + twoDigitYear
  }

  private func explicitFinnishBirthCentury() -> Int? {
    guard
      isFinnishDocument,
      let raw = optionalData,
      raw.count == TravelDocumentValues.finnishHetuLength,
      let expectedPrefix = Self.hetuDatePrefix(fromMrzDate: dateOfBirth),
      raw.hasPrefix(expectedPrefix)
    else {
      return nil
    }
    let sepIndex = raw.index(
      raw.startIndex, offsetBy: TravelDocumentValues.finnishHetuSeparatorIndex)
    let marker = raw[sepIndex]
    if marker == "+" {
      return TravelDocumentValues.century1800
    }
    if Self.finnish1900sMarkers.contains(marker) {
      return TravelDocumentValues.century1900
    }
    if Self.finnish2000sMarkers.contains(marker) {
      return TravelDocumentValues.century2000
    }
    return nil
  }
}
