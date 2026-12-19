// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Displays the images, parsed MRZ identity fields, and chip authenticity
/// verification badges of a read ICAO Doc 9303 travel document, with explicit
/// user-initiated Save Portrait and Save Signature export actions.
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

    var filenameStem: String {
      switch self {
      case .portrait:
        "portrait"

      case .signature:
        "signature"
      }
    }
  }

  internal let document: TravelDocumentData
  internal let modelName: String?

  @State private var exportDocument: TravelDocumentImageExport?
  @State private var exportFilename = ""
  @State private var isExporting = false
  @State private var exportNotice: String?

  internal var body: some View {
    Group {
      imagesSection
      mrzSection
      authenticitySection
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
    } header: {
      CompactSectionHeader(title: String(localized: "Biometrics"))
    }
  }

  @ViewBuilder private var mrzSection: some View {
    Section {
      if let mrz = document.parsedMrz {
        LabeledContent(String(localized: "Surname"), value: mrz.surname)
        LabeledContent(String(localized: "Given Names"), value: mrz.givenNames)
        LabeledContent(
          String(localized: "Document Type"),
          value: "\(mrz.documentType) (\(Self.formatLabel(mrz.format)))"
        )
        LabeledContent(String(localized: "Document Number"), value: mrz.documentNumber)
        LabeledContent(String(localized: "Issuing Country"), value: mrz.issuingCountry)
        LabeledContent(String(localized: "Nationality"), value: mrz.nationality)
        LabeledContent(String(localized: "Date of Birth"), value: mrz.dateOfBirth)
        LabeledContent(String(localized: "Sex"), value: Self.sexLabel(mrz.sex))
        LabeledContent(String(localized: "Date of Expiry"), value: mrz.dateOfExpiry)
        if let optionalData = mrz.optionalData {
          LabeledContent(String(localized: "Personal Number"), value: optionalData)
        }
      } else {
        Text(document.mrzString)
          .font(.caption.monospaced())
      }
    } header: {
      CompactSectionHeader(title: String(localized: "Machine Readable Zone"))
    }
  }

  @ViewBuilder private var authenticitySection: some View {
    Section {
      if let modelName {
        LabeledContent(String(localized: "Chip"), value: modelName)
      }
      securityStatusRows
      dataGroupInventoryRows
    } header: {
      CompactSectionHeader(title: String(localized: "Chip Security"))
    }
  }

  @ViewBuilder private var securityStatusRows: some View {
    if let integrity = document.sodIntegrity {
      statusRow(
        title: String(localized: "EF.SOD Hashes"),
        status: Self.integrityText(integrity),
        verified: integrity.allMatched
      )
    }
    if let chipAuth = document.chipAuthentication {
      statusRow(
        title: String(localized: "Chip Authentication (DG14)"),
        status: Self.chipAuthText(chipAuth),
        verified: Self.isChipAuthVerified(chipAuth)
      )
    }
    if let activeAuth = document.activeAuthentication {
      statusRow(
        title: String(localized: "Active Authentication (DG15)"),
        status: Self.activeAuthText(activeAuth),
        verified: Self.isActiveAuthVerified(activeAuth)
      )
    }
  }

  @ViewBuilder private var dataGroupInventoryRows: some View {
    if !document.dataGroups.isEmpty {
      LabeledContent(
        String(localized: "Data Groups"),
        value: document.dataGroups.map { "DG\($0.rawValue)" }.joined(separator: ", ")
      )
    }
    if document.dataGroups.contains(.dg3) {
      Text(String(localized: "DG3 fingerprints are protected by Extended Access Control."))
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }

  private static func formatLabel(_ format: TravelDocumentMrz.Format) -> String {
    switch format {
    case .td1:
      "TD1"

    case .td3:
      "TD3"
    }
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

  private static func integrityText(_ integrity: TravelDocumentIntegrity) -> String {
    if integrity.allMatched {
      return String(localized: "Verified (\(integrity.matchedGroups.count) groups)")
    }
    return String(localized: "Mismatch detected")
  }

  private static func chipAuthText(_ outcome: ChipAuthentication.Outcome) -> String {
    switch outcome {
    case .verified(let protocolLabel):
      String(localized: "Verified (\(protocolLabel))")

    case .noSupportedProtocol:
      String(localized: "Unsupported protocol")

    case .unsupportedCurve:
      String(localized: "Unsupported curve")

    case .mseRejected, .generalAuthenticateRejected, .verificationFailed:
      String(localized: "Failed")
    }
  }

  private static func isChipAuthVerified(_ outcome: ChipAuthentication.Outcome) -> Bool {
    if case .verified = outcome {
      return true
    }
    return false
  }

  private static func activeAuthText(_ outcome: ActiveAuthentication.Outcome) -> String {
    switch outcome {
    case .verified:
      String(localized: "Verified")

    case .cardRejected, .signatureInvalid:
      String(localized: "Failed")
    }
  }

  private static func isActiveAuthVerified(_ outcome: ActiveAuthentication.Outcome) -> Bool {
    if case .verified = outcome {
      return true
    }
    return false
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

  private func statusRow(title: String, status: String, verified: Bool) -> some View {
    LabeledContent(title) {
      Label(
        status,
        systemImage: verified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
      )
      .foregroundStyle(verified ? .green : .orange)
    }
  }

  private func startExport(_ image: TravelDocumentImage, target: ExportTarget) {
    let wrapper = TravelDocumentImageExport(image: image)
    exportDocument = wrapper
    exportFilename = "\(target.filenameStem).\(wrapper.fileExtension)"
    isExporting = true
  }
}
