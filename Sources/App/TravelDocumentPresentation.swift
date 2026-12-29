// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import Foundation

  /// Display choices shared by local and paired travel documents.
  internal struct TravelDocumentPresentation {
    internal struct Row {
      internal let field: TravelDocumentFields.Field
      internal let label: String
      internal let value: String
    }

    internal let values: [TravelDocumentFields.Field: String]

    /// Preserve separators and any word already written in mixed case.
    internal var heading: String {
      let name = [values[.givenNames], values[.surname]].compactMap(\.self).joined(separator: " ")
      return name.trimmingCharacters(in: .whitespaces).replacing(/\p{L}[\p{L}\p{M}]*/) { match in
        let word = String(match.output)
        return word.contains(where: \.isLowercase) ? word : word.capitalized
      }
    }

    private var numberLabel: String {
      switch values[.documentType] {
      case "TD1":
        String(localized: "Card number")
      case "TD3":
        String(localized: "Passport")
      default:
        TravelDocumentDetails.label(.documentNumber)
      }
    }

    /// Keep the verified spelling and document order on exported files.
    internal func filename(for item: TravelDocumentMedia.Item, fileExtension: String) -> String {
      let name = [values[.surname], values[.givenNames]].compactMap(\.self).joined(separator: " ")
      let kind = item == .portrait ? "Portrait" : "Signature"
      return "\(name.isEmpty ? "RefineID" : name) - \(kind).\(fileExtension)"
    }

    internal func rows(locale: Locale) -> [Row] {
      let finnish = locale.language.languageCode?.identifier == "fi"
      let dates = DateFormatter()
      dates.locale = locale
      dates.calendar = Calendar(identifier: .gregorian)
      if finnish {
        dates.dateFormat = "d.M.yyyy"
      } else {
        dates.dateStyle = .medium
      }
      var rows: [Row] = []
      func add(_ field: TravelDocumentFields.Field, label: String? = nil) {
        guard let value = values[field] else { return }
        let text: String
        if field == .dateOfBirth || field == .dateOfExpiry,
          let date = TravelDocumentFields.calendar.date(from: value)
        {
          text = dates.string(from: date)
        } else {
          text = value
        }
        rows.append(
          Row(field: field, label: label ?? TravelDocumentDetails.label(field), value: text))
      }
      add(.dateOfBirth)
      add(.personalNumber)
      if let country = values[.nationality], country == values[.issuingCountry] {
        if !finnish || country != "FIN" {
          add(.nationality, label: String(localized: "Nationality & Issuing Country"))
        }
      } else {
        add(.nationality)
        add(.issuingCountry)
      }
      add(.documentNumber, label: numberLabel)
      add(.dateOfExpiry)
      return rows
    }
  }
#endif
