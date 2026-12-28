// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Displays the portrait, signature, and personal details of a read ICAO
/// Doc 9303 travel document, with explicit Save Portrait and Save Signature
/// export actions.
internal struct TravelDocumentResultSection: View {
  internal let document: TravelDocumentData

  internal var body: some View {
    TravelDocumentImages(
      portrait: document.faceImage, signature: document.signatureImage, mrz: document.parsedMrz)
    detailsSection
  }

  @ViewBuilder private var detailsSection: some View {
    Section {
      if let mrz = document.parsedMrz {
        LabeledContent(String(localized: "Surname"), value: mrz.surname)
        LabeledContent(String(localized: "Given Names"), value: mrz.givenNames)
        LabeledContent(String(localized: "Date of Birth"), value: Self.formattedBirthDate(mrz))
        LabeledContent(String(localized: "Sex"), value: Self.sexLabel(mrz.sex))
        if let personalNumber = mrz.formattedPersonalNumber() {
          LabeledContent(String(localized: "Personal Number"), value: personalNumber)
        }
        if mrz.nationality == mrz.issuingCountry {
          LabeledContent(
            String(localized: "Nationality & Issuing Country"),
            value: mrz.nationality
          )
        } else {
          LabeledContent(String(localized: "Nationality"), value: mrz.nationality)
          LabeledContent(String(localized: "Issuing Country"), value: mrz.issuingCountry)
        }
        LabeledContent(
          String(localized: "Document Type"),
          value: Self.documentTypeLabel(mrz)
        )
        LabeledContent(String(localized: "Document Number"), value: mrz.documentNumber)
        LabeledContent(String(localized: "Date of Expiry"), value: Self.formattedExpiryDate(mrz))
      } else {
        Text(document.mrzString)
          .font(.caption.monospaced())
      }
    }
  }

  private static func documentTypeLabel(_ mrz: TravelDocumentMrz) -> String {
    switch mrz.format {
    case .td3:
      String(localized: "Passport")

    case .td1:
      String(localized: "Identity Card")
    }
  }

  private static func formattedBirthDate(_ mrz: TravelDocumentMrz) -> String {
    guard let date = mrz.resolvedDateOfBirth() else {
      return mrz.dateOfBirth
    }
    return date.formatted(date: .long, time: .omitted)
  }

  private static func formattedExpiryDate(_ mrz: TravelDocumentMrz) -> String {
    guard let date = mrz.resolvedDateOfExpiry() else {
      return mrz.dateOfExpiry
    }
    return date.formatted(date: .long, time: .omitted)
  }

  private static func sexLabel(_ sex: TravelDocumentMrz.Sex) -> String {
    switch sex {
    case .female:
      String(localized: "Female")

    case .male:
      String(localized: "Male")

    case .unspecified:
      String(localized: "Unspecified")
    }
  }
}
