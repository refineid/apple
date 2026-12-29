// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A separately consented, parsed DG1 value in RAPP section 9.4.
///
/// The two low selection bits belong to the images.
public enum RappTravelDetail: UInt16, CaseIterable, Sendable {
  /// Gregorian calendar date in YYYY-MM-DD format.
  case dateOfBirth = 16
  /// Gregorian calendar date in YYYY-MM-DD format.
  case dateOfExpiry = 2_048
  /// Document number.
  case documentNumber = 1_024
  /// TD1 or TD3.
  case documentType = 512
  /// Secondary identifiers in document order.
  case givenNames = 8
  /// Three-letter ICAO issuing country code.
  case issuingCountry = 256
  /// Three-letter ICAO nationality code.
  case nationality = 128
  /// Personal number when present.
  case personalNumber = 64
  /// M, F or X.
  case sex = 32
  /// Primary identifier, with spaces between words.
  case surname = 4

  private enum Limits {
    static let name = 39
    static let country = 3
    static let number = 23
    static let personal = 15
    static let yearDigits = 4
    static let datePartDigits = 2
    static let dateLengths = [yearDigits, datePartDigits, datePartDigits]
    static let leapCycle = 4
    static let century = 100
    static let fullCycle = 400
    static let longMonth = 31
    static let shortMonth = 30
    static let commonFebruary = 28
    static let monthLengths = [
      longMonth, commonFebruary, longMonth, shortMonth, longMonth, shortMonth, longMonth, longMonth,
      shortMonth, longMonth, shortMonth, longMonth,
    ]
    static let february = 2
  }

  /// In document order for review and display.
  public static let documentOrder = allCases.sorted { $0.rawValue < $1.rawValue }

  /// Mask selecting just this value.
  public var selection: RappTravelRequest.Fields { .init(rawValue: rawValue) }

  internal var optional: Bool { self == .givenNames || self == .personalNumber }

  internal var key: String {
    switch self {
    case .surname:
      "surname"
    case .givenNames:
      "given_names"
    case .dateOfBirth:
      "date_of_birth"
    case .sex:
      "sex"
    case .personalNumber:
      "personal_number"
    case .nationality:
      "nationality"
    case .issuingCountry:
      "issuing_country"
    case .documentType:
      "document_type"
    case .documentNumber:
      "document_number"
    case .dateOfExpiry:
      "date_of_expiry"
    }
  }

  private static func calendarDate(_ value: String) -> Bool {
    let parts = value.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.map(\.count) == Limits.dateLengths,
      parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
      let year = parts.first.flatMap({ Int($0) }), year > 0,
      let month = Int(parts[1]), (1...Limits.monthLengths.count).contains(month),
      let day = parts.last.flatMap({ Int($0) })
    else { return false }
    let leap =
      year.isMultiple(of: Limits.leapCycle)
      && (!year.isMultiple(of: Limits.century) || year.isMultiple(of: Limits.fullCycle))
    let maximum = Limits.monthLengths[month - 1] + (leap && month == Limits.february ? 1 : 0)
    return (1...maximum).contains(day)
  }

  /// Reject non-ASCII, unparsed MRZ fields and out-of-profile text on both peers.
  internal func accepts(_ value: String) -> Bool {
    guard !value.isEmpty, value.allSatisfy(\.isASCII) else { return false }
    switch self {
    case .surname, .givenNames:
      return value.utf8.count <= Limits.name
        && value.split(separator: " ", omittingEmptySubsequences: false).allSatisfy { word in
          !word.isEmpty && word.allSatisfy(\.isUppercase)
        }
    case .dateOfBirth, .dateOfExpiry:
      return Self.calendarDate(value)
    case .sex:
      return ["M", "F", "X"].contains(value)
    case .personalNumber:
      return value.utf8.count <= Limits.personal
        && value.allSatisfy { $0.isUppercase || $0.isNumber || $0 == "+" || $0 == "-" }
    case .nationality, .issuingCountry:
      return value.utf8.count == Limits.country && value.allSatisfy(\.isUppercase)
    case .documentType:
      return value == "TD1" || value == "TD3"
    case .documentNumber:
      return value.utf8.count <= Limits.number && value.allSatisfy { $0.isUppercase || $0.isNumber }
    }
  }

}
