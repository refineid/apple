// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import SwiftUI

  /// Standalone Travel Document (`eMRTD`) inspection window on macOS.
  ///
  /// Opened on demand from the View menu (`Travel Document...`), never shown
  /// at launch, never restored across restarts, sized strictly to its content,
  /// and clears all personal and biometric data from memory when closed.
  internal struct TravelDocumentWindow: Scene {
    /// Only the menu gesture can select a scanner.
    ///
    /// Local passport reads also open this window and must never start a paired request.
    @MainActor
    @Observable
    internal final class Selection {
      internal static var hasLocalCard: Bool {
        guard let registry = DocumentRegistry.readersForDisplay else { return false }
        return registry.insertions.values.contains { TravelTab.accepts($0.observation) }
      }

      internal static var canOpen: Bool {
        if hasLocalCard { return true }
        #if REFINEID_REMOTE_CARD
          return RemoteTravelScanner(.standalone) != nil
        #else
          return false
        #endif
      }

      #if REFINEID_REMOTE_CARD
        internal var remote: RemoteTravelPresentation?
      #endif

      internal func openLocal(_ openWindow: OpenWindowAction) {
        guard Self.hasLocalCard else { return }
        #if REFINEID_REMOTE_CARD
          remote?.reads.clear()
          remote = nil
        #endif
        openWindow(id: TravelDocumentWindow.windowID)
      }

      internal func openFromMenu(_ openWindow: OpenWindowAction) {
        if Self.hasLocalCard {
          openLocal(openWindow)
          return
        }
        #if REFINEID_REMOTE_CARD
          // A lost phone session never authorizes a local credential prompt.
          guard let scanner = RemoteTravelScanner(.standalone) else { return }
          if remote?.scanner != scanner {
            remote?.reads.clear()
            remote = RemoteTravelPresentation(scanner: scanner)
          }
          openWindow(id: TravelDocumentWindow.windowID)
        #endif
      }
    }

    private struct Content: View {
      #if REFINEID_REMOTE_CARD
        private static let width: CGFloat = 520
      #endif
      @Environment(\.dismissWindow)
      private var dismissWindow

      let selection: Selection

      var body: some View {
        #if REFINEID_REMOTE_CARD
          if let opening = selection.remote {
            RemoteTravelView(opening: opening) {
              if selection.remote === opening { dismissWindow(id: TravelDocumentWindow.windowID) }
            }
            .id(opening.id)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: Self.width)
            .onDisappear {
              if selection.remote === opening { selection.remote = nil }
            }
          } else {
            localContent
          }
        #else
          localContent
        #endif
      }

      private var localContent: some View {
        TravelDocumentView()
          .onChange(of: Selection.hasLocalCard, initial: true) { _, present in
            guard !present else { return }
            #if REFINEID_REMOTE_CARD
              guard selection.remote == nil else { return }
            #endif
            dismissWindow(id: TravelDocumentWindow.windowID)
          }
      }
    }

    /// Scene and AppKit window identifier.
    internal static let windowID = "travel-document"

    internal let selection: Selection

    internal var body: some Scene {
      Window(String(localized: "Travel Document"), id: Self.windowID) {
        Content(selection: selection)
          .writingToolsBehavior(.disabled)
          .windowFullScreenBehavior(.disabled)
      }
      .windowResizability(.contentSize)
      .defaultLaunchBehavior(.suppressed)
      .restorationBehavior(.disabled)
      .commandsRemoved()
    }
  }

#endif
