// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// A bounded preview with export actions bound to the original verified image.
  internal struct TravelDocumentPicture: View {
    private enum Layout {
      static let portraitWidth: CGFloat = 156
      static let portraitHeight: CGFloat = 192
      static let cornerRadius: CGFloat = 8
      static let signatureWidth: CGFloat = 192
      static let signatureHeight: CGFloat = 68
      static let signatureMargin: CGFloat = 12
      static let baseline: CGFloat = 0.9
    }

    private struct Preview {
      let source: TravelDocumentImage
      let pixels: CGImage?
    }

    internal let image: TravelDocumentImage
    internal let item: TravelDocumentMedia.Item
    internal let save: () -> Void

    @State private var preview: Preview?

    private var identifier: String {
      item == .portrait ? "TravelDocumentPortrait" : "TravelDocumentSignature"
    }

    internal var body: some View {
      VStack(spacing: 0) {
        if let preview, preview.source == image {
          if let pixels = preview.pixels {
            Menu {
              actions
            } label: {
              picture(pixels)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel(item == .portrait ? Text("Portrait") : Text("Signature"))
            .accessibilityIdentifier("show" + identifier)
          } else {
            Text("Could not read travel document data.").foregroundStyle(.secondary)
          }
        } else {
          Color.clear
            .frame(height: item == .portrait ? Layout.portraitHeight : Layout.signatureHeight)
            .accessibilityHidden(true)
        }
      }
      .accessibilityElement(children: .contain)
      .task(id: image) {
        guard preview?.source != image else { return }
        let pixels = await TravelDocumentImageRenderer.preview(image, for: item)
        guard !Task.isCancelled else { return }
        preview = Preview(source: image, pixels: pixels)
      }
    }

    @ViewBuilder private var actions: some View {
      Button("Copy", systemImage: "doc.on.doc") {
        TravelDocumentImageRenderer.copy(image)
      }
      .accessibilityIdentifier("copy" + identifier)
      Button("Save", systemImage: "square.and.arrow.down", action: save)
        .accessibilityIdentifier("save" + identifier)
    }

    @ViewBuilder
    private func picture(_ pixels: CGImage) -> some View {
      let bitmap = Image(decorative: pixels, scale: 1).resizable()
      if item == .portrait {
        bitmap
          .scaledToFit()
          .frame(maxWidth: Layout.portraitWidth, maxHeight: Layout.portraitHeight)
          .clipShape(RoundedRectangle(cornerRadius: Layout.cornerRadius))
      } else {
        let scale = min(
          Layout.signatureWidth / CGFloat(pixels.width),
          Layout.signatureHeight / CGFloat(pixels.height))
        Color.primary
          .mask { bitmap.colorInvert().luminanceToAlpha() }
          .frame(width: CGFloat(pixels.width) * scale, height: CGFloat(pixels.height) * scale)
          .padding(.horizontal, Layout.signatureMargin)
          .background {
            GeometryReader { proxy in
              Rectangle()
                .fill(.secondary)
                .frame(height: 1)
                .offset(y: proxy.size.height * Layout.baseline)
            }
          }
      }
    }
  }
#endif
