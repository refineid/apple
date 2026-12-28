// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Only decodable images have copy and save actions.
internal struct TravelDocumentImages: View {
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

  internal let portrait: TravelDocumentImage?
  internal let signature: TravelDocumentImage?
  internal let mrz: TravelDocumentMrz?

  @State private var exportDocument: TravelDocumentImageExport?
  @State private var exportFilename = ""
  @State private var isExporting = false
  @State private var exportNotice: String?

  internal var body: some View {
    Section {
      let face = portrait.flatMap(TravelDocumentImageRenderer.decode)
      let mark = signature.flatMap(TravelDocumentImageRenderer.decode)
      if face != nil || mark != nil {
        HStack(alignment: .top, spacing: Layout.imageSpacing) {
          if let portrait, let face {
            imageCard(portrait, pixels: face, target: .portrait)
          }
          if let signature, let mark {
            imageCard(signature, pixels: mark, target: .signature)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text("No images available.")
          .foregroundStyle(.secondary)
      }
      if let exportNotice {
        Text(exportNotice)
          .font(.footnote)
          .foregroundStyle(.red)
      }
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

  private func imageCard(
    _ image: TravelDocumentImage, pixels: CGImage, target: ExportTarget
  ) -> some View {
    let face = target == .portrait
    let label = face ? String(localized: "Portrait") : String(localized: "Signature")
    let identifier = face ? "TravelDocumentPortrait" : "TravelDocumentSignature"
    let copyButton = Button("Copy", systemImage: "doc.on.doc") {
      TravelDocumentImageRenderer.copy(pixels)
    }
    .accessibilityIdentifier("copy" + identifier)
    return VStack(alignment: .leading, spacing: Layout.stackSpacing) {
      Menu {
        copyButton
      } label: {
        Image(decorative: pixels, scale: 1)
          .resizable()
          .scaledToFit()
          .frame(
            maxWidth: face ? Layout.portraitMaxWidth : Layout.signatureMaxWidth,
            maxHeight: face ? Layout.portraitMaxHeight : Layout.signatureMaxHeight
          )
          .padding(face ? 0 : Layout.imagePadding)
          .background(face ? Color.clear : Color.white)
          .clipShape(RoundedRectangle(cornerRadius: Layout.imageCornerRadius))
      }
      #if os(macOS)
        .menuStyle(.borderlessButton)
      #endif
      .menuIndicator(.hidden)
      .accessibilityLabel(Text(label))
      .accessibilityIdentifier("show" + identifier)
      .contextMenu { copyButton }
      Button(face ? String(localized: "Save Portrait…") : String(localized: "Save Signature…")) {
        startExport(image, target: target)
      }
      .buttonStyle(.borderless)
      .accessibilityIdentifier("save" + identifier)
    }
  }

  private func startExport(_ image: TravelDocumentImage, target: ExportTarget) {
    let wrapper = TravelDocumentImageExport(image: image)
    exportDocument = wrapper
    exportFilename = TravelDocumentImageExport.defaultFilename(
      prefix: target.localizedPrefix,
      mrz: mrz,
      fileExtension: wrapper.fileExtension
    )
    isExporting = true
  }
}
