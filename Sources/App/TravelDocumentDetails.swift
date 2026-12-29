// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Local and paired results share one layout while approval lists every requested field.
internal struct TravelDocumentDetails: View {
  internal let values: [TravelDocumentFields.Field: String]

  #if os(iOS)
    @Environment(\.locale)
    private var locale
    @Environment(\.dynamicTypeSize)
    private var typeSize

    internal var body: some View {
      let rows = TravelDocumentPresentation(values: values).rows(locale: locale)
      if !rows.isEmpty {
        Section {
          ForEach(rows, id: \.field) { row in
            let layout =
              typeSize.isAccessibilitySize
              ? AnyLayout(VStackLayout(alignment: .leading))
              : AnyLayout(HStackLayout())
            layout {
              Text(verbatim: row.label)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
              Text(verbatim: row.value)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .frame(
                  maxWidth: .infinity,
                  alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("travelDetail" + String(describing: row.field))
          }
        }
      }
    }
  #else

    private var combinedCountry: String? {
      guard let country = values[.nationality], country == values[.issuingCountry] else {
        return nil
      }
      return country
    }

    internal var body: some View {
      if TravelDocumentFields.displayOrder.contains(where: { values[$0] != nil }) {
        Section {
          ForEach(TravelDocumentFields.displayOrder, id: \.self) { field in
            if field == .nationality, let combinedCountry {
              LabeledContent(
                String(localized: "Nationality & Issuing Country"), value: combinedCountry)
            } else if let value = values[field], field != .issuingCountry || combinedCountry == nil
            {
              LabeledContent(Self.label(field), value: Self.display(value, as: field))
            }
          }
        }
      }
    }
  #endif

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
