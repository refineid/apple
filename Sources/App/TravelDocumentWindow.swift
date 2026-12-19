// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import SwiftUI

  /// Standalone Travel Document (`eMRTD`) inspection window on macOS.
  ///
  /// Opened on demand from the View menu (`Travel Document...`), never shown
  /// at launch, never restored across restarts, and clears all personal and
  /// biometric data from memory as soon as it closes.
  internal struct TravelDocumentWindow: Scene {
    private enum Layout {
      static let width: CGFloat = 560
      static let height: CGFloat = 680
    }

    /// Scene and AppKit window identifier.
    internal static let windowID = "travel-document"

    internal var body: some Scene {
      Window(String(localized: "Travel Document"), id: Self.windowID) {
        TravelDocumentView()
          .writingToolsBehavior(.disabled)
          .windowFullScreenBehavior(.disabled)
      }
      .defaultSize(width: Layout.width, height: Layout.height)
      .defaultLaunchBehavior(.suppressed)
      .restorationBehavior(.disabled)
      .commandsRemoved()
    }
  }

#endif
