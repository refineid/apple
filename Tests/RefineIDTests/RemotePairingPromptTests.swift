// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD

  import AppKit
  import CardCore
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  /// The phone code keeps only what a code holds.
  @MainActor
  @Suite
  internal struct RemotePairingPromptTests {
    @Test
    internal func inlinePromptFitsTheReaderRow() throws {
      let rowHeight = StatusView().statusRowHeight
      for direction in [LayoutDirection.leftToRight, .rightToLeft] {
        let prompt = RemotePairingPromptView()
          .environment(\.layoutDirection, direction)
          .frame(width: MacVoiceOverJourneysTests.WindowMetrics.width)
          .background(.background)
        let image = try #require(ImageRenderer(content: prompt).cgImage)
        #expect(CGFloat(image.height) <= rowHeight)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        Attachment.record(png, named: "pairing-\(direction).png")
      }
    }

    @Test
    internal func typedCodeIsCanonicalized() {
      #expect(RemotePairingPromptView.limitedCode("7kx4m9") == "7KX4M9")
      #expect(RemotePairingPromptView.limitedCode("7K X4-M9") == "7KX4M9")
      #expect(RemotePairingPromptView.limitedCode("ol").isEmpty)
      #expect(RemotePairingPromptView.limitedCode("7KoX4") == "7KX4")
    }

    @Test
    internal func strayCharactersAreDroppedAlone() {
      #expect(RemotePairingPromptView.limitedCode("7K!X4") == "7KX4")
      #expect(RemotePairingPromptView.limitedCode("7KUX4") == "7KX4")
    }

    @Test
    internal func typedCodeStopsAtItsLength() {
      #expect(RemotePairingPromptView.limitedCode("7KX4M9AB") == "7KX4M9")
    }
  }

#endif
