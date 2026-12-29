// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Century-resolved calendar dates and Finnish personal identity code (HETU)
/// formatting derived from ``TravelDocumentMrz``.
extension TravelDocumentMrz {
  private struct Birth {
    let date: Date
    let number: String?
  }

  private struct TwoDigitDate {
    let year: Int
    let month: Int
    let day: Int
  }

  /// Finnish 1900s HETU century markers (classic `-` plus 2023+ letters).
  private static let finnish1900sMarkers: Set<Character> = ["-", "Y", "X", "W", "V", "U"]

  /// Finnish 2000s HETU century markers (classic `A` plus 2023+ letters).
  private static let finnish2000sMarkers: Set<Character> = ["A", "B", "C", "D", "E", "F"]

  private static let individualRange = 2...899
  private static let checkCharacters = Array("0123456789ABCDEFHJKLMNPRSTUVWXY")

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

  /// Finnish government decree 690/2022, section 2.
  private static func validNumber(_ raw: String, prefix: String) -> Bool {
    guard raw.count == TravelDocumentValues.finnishHetuLength, raw.hasPrefix(prefix) else {
      return false
    }
    let digits = raw.dropFirst(TravelDocumentValues.finnishHetuSeparatorIndex + 1).dropLast()
    guard digits.allSatisfy(\.isNumber), let serial = Int(digits), individualRange.contains(serial),
      let combined = Int(prefix + digits)
    else { return false }
    return raw.last == checkCharacters[combined % checkCharacters.count]
  }

  /// Resolves the two-digit MRZ birth date (`YYMMDD`) into a calendar `Date`.
  ///
  /// Uses a Finnish HETU century marker when present; otherwise resolves the
  /// birth date to the latest valid day on or before the read day or an explicit `referenceDate`.
  public func resolvedDateOfBirth(referenceDate: Date? = nil) -> Date? {
    resolveBirth(reference: referenceDate)?.date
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

  /// Formats a validated Finnish personal number from the document issuer.
  ///
  /// Other optional data remains local to the parser.
  public func formattedPersonalNumber(referenceDate: Date? = nil) -> String? {
    resolveBirth(reference: referenceDate)?.number
  }

  private func resolveBirth(reference explicitDate: Date?) -> Birth? {
    guard let parts = Self.parseTwoDigitDate(dateOfBirth),
      let reference = explicitDate ?? Calendar(identifier: .gregorian).date(from: referenceDay)
    else { return nil }
    func candidate(in century: Int) -> Date? {
      guard
        let date = Self.gregorianDate(
          year: century + parts.year, month: parts.month, day: parts.day),
        date <= reference
      else { return nil }
      return date
    }

    let earlier = candidate(in: TravelDocumentValues.century1900)
    let later = candidate(in: TravelDocumentValues.century2000)
    guard let latest = later ?? earlier else { return nil }
    let fallback = Birth(date: latest, number: nil)
    guard issuingCountry == TravelDocumentValues.finlandCountryCode, let optionalData
    else { return fallback }

    let prefix = String(format: "%02d%02d%02d", parts.day, parts.month, parts.year)
    var match: Birth?
    for field in optionalData.split(separator: " ") {
      var raw = String(field)
      guard Self.validNumber(raw, prefix: prefix) else { continue }
      let index = raw.index(
        raw.startIndex, offsetBy: TravelDocumentValues.finnishHetuSeparatorIndex)
      // A filler cannot establish a modern century marker. Restore the dash
      // only when the older date is the sole possible birth date.
      let marker = raw[index]
      let date: Date?
      if marker == "<", later == nil {
        date = earlier
        raw.replaceSubrange(index...index, with: "-")
      } else if Self.finnish1900sMarkers.contains(marker) {
        date = earlier
      } else if Self.finnish2000sMarkers.contains(marker) {
        date = later
      } else {
        continue
      }
      guard let date else { continue }
      if let match, match.number != raw {
        return match.date == date ? Birth(date: date, number: nil) : fallback
      }
      match = Birth(date: date, number: raw)
    }
    return match ?? fallback
  }
}
