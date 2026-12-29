// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The same labels and field order govern approval and the local and paired result views.
internal struct TravelDocumentDetails: View {
  internal let values: [TravelDocumentFields.Field: String]

  private var combinedCountry: String? {
    guard let country = values[.nationality], country == values[.issuingCountry] else { return nil }
    return country
  }

  internal var body: some View {
    if !values.isEmpty {
      Section {
        ForEach(TravelDocumentFields.documentOrder, id: \.self) { field in
          if field == .nationality, let combinedCountry {
            LabeledContent(
              String(localized: "Nationality & Issuing Country"), value: combinedCountry)
          } else if let value = values[field], field != .issuingCountry || combinedCountry == nil {
            LabeledContent(Self.label(field), value: Self.display(value, as: field))
          }
        }
      }
    }
  }

  nonisolated internal static func label(_ field: TravelDocumentFields.Field) -> String {
    switch field {
    case .surname:
      String(localized: "Surname")
    case .givenNames:
      String(localized: "Given Names")
    case .dateOfBirth:
      String(localized: "Date of Birth")
    case .sex:
      String(localized: "Sex")
    case .personalNumber:
      String(localized: "Personal Number")
    case .nationality:
      String(localized: "Nationality")
    case .issuingCountry:
      String(localized: "Issuing Country")
    case .documentType:
      String(localized: "Document Type")
    case .documentNumber:
      String(localized: "Document Number")
    case .dateOfExpiry:
      String(localized: "Date of Expiry")
    }
  }

  private static func display(_ value: String, as field: TravelDocumentFields.Field) -> String {
    switch field {
    case .documentType:
      return value == "TD3" ? String(localized: "Passport") : String(localized: "Identity Card")
    case .sex:
      switch value {
      case "F":
        return String(localized: "Female")
      case "M":
        return String(localized: "Male")
      default:
        return String(localized: "Unspecified")
      }
    case .dateOfBirth, .dateOfExpiry:
      return TravelDocumentFields.calendar.date(from: value)?.formatted(date: .long, time: .omitted)
        ?? value
    default:
      return value
    }
  }
}
