// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Displays the portrait, signature, and personal details of a read ICAO
/// Doc 9303 travel document, with explicit Save Portrait and Save Signature
/// export actions.
internal struct TravelDocumentResultSection: View {
  private enum Layout {
    static let portraitMaxWidth: CGFloat = 160
    static let portraitMaxHeight: CGFloat = 210
    static let signatureMaxWidth: CGFloat = 220
    static let signatureMaxHeight: CGFloat = 84
    static let imageCornerRadius: CGFloat = 8
    static let imagePadding: CGFloat = 6
    static let imageSpacing: CGFloat = 16
    static let stackSpacing: CGFloat = 8
  }

  /// Which image the user chose to export via `.fileExporter`.
  private enum ExportTarget {
    case portrait
    case signature

    var localizedPrefix: String {
      switch self {
      case .portrait:
        String(localized: "travelDocument.export.portrait", defaultValue: "portrait")

      case .signature:
        String(localized: "travelDocument.export.signature", defaultValue: "signature")
      }
    }
  }

  internal let document: TravelDocumentData

  @State private var exportDocument: TravelDocumentImageExport?
  @State private var exportFilename = ""
  @State private var isExporting = false
  @State private var exportNotice: String?

  internal var body: some View {
    Group {
      if document.sodIntegrity?.allMatched == false {
        Section {
          Label(
            String(localized: "Travel document integrity check failed."),
            systemImage: "exclamationmark.triangle.fill"
          )
          .foregroundStyle(.orange)
        }
      }
      imagesSection
      detailsSection
    }
    .fileExporter(
      isPresented: $isExporting,
      document: exportDocument,
      contentType: exportDocument?.contentType ?? .jpeg,
      defaultFilename: exportFilename
    ) { result in
      if case .failure = result {
        exportNotice = String(localized: "Could not save the image.")
      } else {
        exportNotice = nil
      }
      exportDocument = nil
    }
  }

  @ViewBuilder private var imagesSection: some View {
    Section {
      HStack(alignment: .top, spacing: Layout.imageSpacing) {
        if let face = document.faceImage {
          portraitCard(face)
        }
        if let signature = document.signatureImage {
          signatureCard(signature)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let exportNotice {
        Text(exportNotice)
          .font(.footnote)
          .foregroundStyle(.red)
      }
    }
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

  private func portraitCard(_ image: TravelDocumentImage) -> some View {
    VStack(alignment: .leading, spacing: Layout.stackSpacing) {
      if let rendered = TravelDocumentImageRenderer.image(from: image) {
        rendered
          .resizable()
          .scaledToFit()
          .frame(maxWidth: Layout.portraitMaxWidth, maxHeight: Layout.portraitMaxHeight)
          .clipShape(RoundedRectangle(cornerRadius: Layout.imageCornerRadius))
      }
      Button(String(localized: "Save Portrait…")) {
        startExport(image, target: .portrait)
      }
      .accessibilityIdentifier("saveTravelDocumentPortrait")
    }
  }

  private func signatureCard(_ image: TravelDocumentImage) -> some View {
    VStack(alignment: .leading, spacing: Layout.stackSpacing) {
      if let rendered = TravelDocumentImageRenderer.image(from: image) {
        rendered
          .resizable()
          .scaledToFit()
          .frame(maxWidth: Layout.signatureMaxWidth, maxHeight: Layout.signatureMaxHeight)
          .padding(Layout.imagePadding)
          .background(Color.white)
          .clipShape(RoundedRectangle(cornerRadius: Layout.imageCornerRadius))
      }
      Button(String(localized: "Save Signature…")) {
        startExport(image, target: .signature)
      }
      .accessibilityIdentifier("saveTravelDocumentSignature")
    }
  }

  private func startExport(_ image: TravelDocumentImage, target: ExportTarget) {
    let wrapper = TravelDocumentImageExport(image: image)
    exportDocument = wrapper
    exportFilename = TravelDocumentImageExport.defaultFilename(
      prefix: target.localizedPrefix,
      mrz: document.parsedMrz,
      fileExtension: wrapper.fileExtension
    )
    isExporting = true
  }
}
