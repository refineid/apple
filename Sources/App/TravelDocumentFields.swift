// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Parsed travel document details in the order used for review and display.
internal enum TravelDocumentFields {
  internal enum Field: CaseIterable, Sendable {
    case dateOfBirth
    case dateOfExpiry
    case documentNumber
    case documentType
    case givenNames
    case issuingCountry
    case nationality
    case personalNumber
    case sex
    case surname
  }

  internal static let documentOrder: [Field] = [
    .surname, .givenNames, .dateOfBirth, .sex, .personalNumber, .nationality,
    .issuingCountry, .documentType, .documentNumber, .dateOfExpiry,
  ]

  /// The document format is needed for disclosure and to bind later image reads.
  internal static let displayOrder = documentOrder.filter { $0 != .documentType }

  /// Calendar days in the local time zone used by TravelDocumentMrz.
  internal static var calendar: DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }

  internal static func project(_ mrz: TravelDocumentMrz) -> [Field: String] {
    var values: [Field: String] = [:]
    for field in documentOrder {
      values[field] = value(field, from: mrz)
    }
    return values
  }

  internal static func value(_ field: Field, from mrz: TravelDocumentMrz) -> String? {
    switch field {
    case .surname:
      mrz.surname
    case .givenNames:
      mrz.givenNames.isEmpty ? nil : mrz.givenNames
    case .dateOfBirth:
      mrz.resolvedDateOfBirth().map { calendar.string(from: $0) }
    case .sex:
      marker(mrz.sex)
    case .personalNumber:
      mrz.formattedPersonalNumber()
    case .nationality:
      mrz.nationality == "D" ? "DEU" : mrz.nationality
    case .issuingCountry:
      mrz.issuingCountry == "D" ? "DEU" : mrz.issuingCountry
    case .documentType:
      mrz.format == .td3 ? "TD3" : "TD1"
    case .documentNumber:
      mrz.documentNumber
    case .dateOfExpiry:
      mrz.resolvedDateOfExpiry().map { calendar.string(from: $0) }
    }
  }

  private static func marker(_ sex: TravelDocumentMrz.Sex) -> String {
    switch sex {
    case .female:
      "F"
    case .male:
      "M"
    case .unspecified:
      "X"
    }
  }
}
