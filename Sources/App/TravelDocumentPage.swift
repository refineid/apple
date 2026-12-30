// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// Arrange an open document without restarting a read when the display changes.
  internal struct TravelDocumentPage<Status: View>: View {
    @ScaledMetric(relativeTo: .body)
    private var fieldSpacing: CGFloat = 20

    internal let details: TravelDocumentPresentation
    internal let media: TravelDocumentMedia
    internal let loading: Bool
    internal let load: (TravelDocumentMedia.Item) -> Void
    @ViewBuilder internal let status: Status

    @State private var save = TravelDocumentSave()
    @Environment(\.horizontalSizeClass)
    private var widthClass

    internal var body: some View {
      Group {
        if #available(iOS 27.1, *) {
          GeometryReader { bounds in
            if !bounds.reservedRegions(kind: .division).isEmpty
              || (widthClass == .regular && bounds.size.width > bounds.size.height)
            {
              ArrangementView {
                pane { identity }
              } secondary: {
                pane {
                  GroupBox {
                    VStack(alignment: .leading, spacing: fieldSpacing) { fields }
                  }
                }
              }
              .arrangementViewStyle(.split)
            } else {
              compact
            }
          }
        } else {
          compact
        }
      }
      .travelImageExporter($save)
      .privacySensitive()
    }

    private var compact: some View {
      Form {
        identity
        Section { fields }
      }
      .formStyle(.grouped)
    }

    @ViewBuilder private var identity: some View {
      TravelDocumentImages(
        media: media, details: details, loading: loading, load: load, save: $save)
      status
    }

    private var fields: some View {
      TravelDocumentDetails(values: details.values)
    }

    private func pane(@ViewBuilder content: () -> some View) -> some View {
      ScrollView {
        VStack { content() }
          .padding()
      }
      .defaultScrollAnchor(.center, for: .alignment)
      .scrollBounceBehavior(.basedOnSize)
    }
  }
#endif
