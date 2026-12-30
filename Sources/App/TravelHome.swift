// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// One document replaces the pairing control while the rest of home stays mounted.
  internal struct TravelHome: View {
    internal enum Source {
      case local
      case reader(TravelTab)
      #if REFINEID_REMOTE_CARD
        case remote(RemoteTravelPresentation)
      #endif
    }

    internal let source: Source
    internal let close: (Source) -> Void

    internal var body: some View {
      content
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if canClose {
            ToolbarItem(placement: .topBarTrailing) {
              Button(role: .close) { close(source) }
                .accessibilityIdentifier("closeHomeDocument")
            }
          }
        }
        .onDisappear { close(source) }
    }

    private var canClose: Bool {
      if case .reader = source { return false }
      return true
    }

    @ViewBuilder private var content: some View {
      switch source {
      case .local:
        TravelDocumentView()
      case .reader(let tab):
        ReaderTravelView(tab: tab)
          .id(tab.documentID)
      #if REFINEID_REMOTE_CARD
        case .remote(let opening):
          RemoteTravelView(opening: opening) { close(source) }
      #endif
      }
    }
  }
#endif
