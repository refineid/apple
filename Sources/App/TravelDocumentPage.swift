// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// Arrange an open document without restarting a read when the display changes.
  internal struct TravelDocumentPage<Status: View>: View {
    private let fieldWidth: CGFloat = 420

    @ScaledMetric(relativeTo: .body)
    private var fieldSpacing: CGFloat = 20

    internal let details: TravelDocumentPresentation
    internal let media: TravelDocumentMedia
    @Environment(\.travelSummaryOnly)
    private var summaryOnly
    @ViewBuilder internal let status: Status

    @State private var save = TravelDocumentSave()
    @Environment(\.horizontalSizeClass)
    private var widthClass

    internal var body: some View {
      Group {
        if summaryOnly {
          pane { identity }
        } else if #available(iOS 27.1, *) {
          GeometryReader { bounds in
            if !bounds.reservedRegions(kind: .division).isEmpty
              || (widthClass == .regular && bounds.size.width > bounds.size.height)
            {
              ArrangementView {
                pane { identity }
              } secondary: {
                pane { fields }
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
      pane {
        identity
        fields.padding(.top, fieldSpacing)
      }
    }

    @ViewBuilder private var identity: some View {
      TravelDocumentImages(
        media: media, details: details, save: $save)
      status
    }

    private var fields: some View {
      VStack(alignment: .leading, spacing: fieldSpacing) {
        TravelDocumentDetails(values: details.values)
      }
      .frame(maxWidth: fieldWidth)
    }

    private func pane(@ViewBuilder content: () -> some View) -> some View {
      ScrollView {
        VStack { content() }
          .padding()
          .frame(maxWidth: .infinity)
      }
      .defaultScrollAnchor(.center, for: .alignment)
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  extension EnvironmentValues {
    @Entry internal var travelSummaryOnly = false
  }

#endif
