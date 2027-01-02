// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Testing

@testable import RefineIDTestHost

#if os(iOS)
  import CardCore
  import Foundation
  import SwiftUI
#endif

@Suite
internal struct NearFieldHoldLayoutTests {
  private static let iPhone13Width: CGFloat = 390
  private static let iPhone13Height: CGFloat = 844

  #if os(iOS)
    @Test("An empty identity keeps the action bar container at full height")
    @MainActor
    internal func inactiveHomeHeight() throws {
      let size = CGSize(width: Self.iPhone13Width, height: Self.iPhone13Height)
      let home = ZStack { EmptyView() }.homeActionBar { Text("Card") }
      let renderer = ImageRenderer(content: home)
      renderer.proposedSize = ProposedViewSize(size)
      let image = try #require(renderer.uiImage)
      #expect(image.size == size)
    }

    /// Render the actual backing view without opening a Core NFC session.
    @Test
    @MainActor
    internal func holdPictureMatchesSetupKind() throws {
      let organization = try holdPicture(for: .organization)
      let personal = try holdPicture(for: .personal)
      Attachment.record(organization, named: "organization-hold.png")
      Attachment.record(personal, named: "personal-hold.png")
      #expect(organization != personal)
    }

    @MainActor
    private func holdPicture(for kind: ContactlessCardKind) throws -> Data {
      let view = NearFieldHoldInstructionView(kind: kind)
        .frame(width: Self.iPhone13Width, height: Self.iPhone13Height)
      let renderer = ImageRenderer(content: view)
      return try #require(renderer.uiImage?.pngData())
    }
  #endif
}
