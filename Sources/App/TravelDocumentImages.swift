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

  internal let media: TravelDocumentMedia
  #if os(iOS)
    internal let details: TravelDocumentPresentation
  #else
    internal let mrz: TravelDocumentMrz?
  #endif
  internal let loading: Bool
  internal let load: (TravelDocumentMedia.Item) -> Void

  #if os(iOS)
    @Binding internal var save: TravelDocumentSave
  #else
    @State private var save = TravelDocumentSave()
  #endif

  internal var body: some View {
    Section {
      #if os(macOS)
        HStack(alignment: .top, spacing: Layout.imageSpacing) { items }
          .frame(maxWidth: .infinity, alignment: .leading)
      #else
        identity
      #endif
      if save.failed {
        Text("Could not save the image.")
          .font(.footnote)
          .foregroundStyle(.red)
      }
    }
    #if os(macOS)
      .travelImageExporter($save)
    #endif
  }

  #if os(iOS)
    private var identity: some View {
      VStack(spacing: Layout.stackSpacing) {
        if let portrait = media.loaded[.portrait] {
          picture(portrait, item: .portrait)
        }
        if let signature = media.loaded[.signature] {
          picture(signature, item: .signature)
        }
        let heading = details.heading
        if !heading.isEmpty {
          Text(verbatim: heading)
            .font(.title2)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("travelIdentityName")
        }
        if !media.pending.isEmpty {
          loadActions
            .padding(.top, Layout.stackSpacing)
        }
      }
      .frame(maxWidth: .infinity)
      .privacySensitive()
    }

    private var loadActions: some View {
      GlassEffectContainer {
        VStack(spacing: Layout.imageSpacing) {
          if media.pending.contains(.portrait) {
            Button("Load photo", systemImage: "photo") { load(.portrait) }
              .accessibilityIdentifier("loadTravelDocumentPortrait")
          }
          if media.pending.contains(.signature) {
            Button("Load signature", systemImage: "signature") { load(.signature) }
              .accessibilityIdentifier("loadTravelDocumentSignature")
          }
        }
        .buttonStyle(.glass)
        .disabled(loading)
      }
    }
  #endif

  #if os(macOS)
    @ViewBuilder private var items: some View {
      if media.pending.contains(.portrait) {
        Button("Load photo") { load(.portrait) }
          .buttonStyle(.borderless)
          .disabled(loading)
          .accessibilityIdentifier("loadTravelDocumentPortrait")
      } else if let portrait = media.loaded[.portrait] {
        picture(portrait, item: .portrait)
      }
      if media.pending.contains(.signature) {
        Button("Load signature") { load(.signature) }
          .buttonStyle(.borderless)
          .disabled(loading)
          .accessibilityIdentifier("loadTravelDocumentSignature")
      } else if let signature = media.loaded[.signature] {
        picture(signature, item: .signature)
      }
      if media.pending.isEmpty, media.loaded.isEmpty {
        Text("No images available.")
          .foregroundStyle(.secondary)
      }
    }
  #endif

  @ViewBuilder
  private func picture(
    _ image: TravelDocumentImage, item: TravelDocumentMedia.Item
  ) -> some View {
    #if os(iOS)
      TravelDocumentPicture(image: image, item: item) { startExport(image, target: item) }
    #else
      if let pixels = TravelDocumentImageRenderer.decode(image) {
        imageCard(image, pixels: pixels, target: item)
      }
    #endif
  }

  #if os(macOS)
    private func imageCard(
      _ image: TravelDocumentImage, pixels: CGImage, target: TravelDocumentMedia.Item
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
        .menuStyle(.borderlessButton)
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
  #endif

  private func startExport(_ image: TravelDocumentImage, target: TravelDocumentMedia.Item) {
    let wrapper = TravelDocumentImageExport(image: image)
    #if os(iOS)
      let filename = details.filename(for: target, fileExtension: wrapper.fileExtension)
    #else
      let prefix =
        target == .portrait
        ? String(localized: "travelDocument.export.portrait", defaultValue: "portrait")
        : String(localized: "travelDocument.export.signature", defaultValue: "signature")
      let filename = TravelDocumentImageExport.defaultFilename(
        prefix: prefix, mrz: mrz, fileExtension: wrapper.fileExtension)
    #endif
    save = TravelDocumentSave(document: wrapper, filename: filename, isPresented: true)
  }
}
