// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// The same generic chip card accompanies PIN 1 and the NFC hold.
  internal struct OrganizationCardIllustration: View {
    @Environment(\.pixelLength)
    private var pixelLength

    internal var body: some View {
      let outline = RoundedRectangle(
        cornerRadius: CardAccessNumberGuidanceLayout.cardCornerRadius, style: .continuous)
      Image(.specimenOrganizationCard)
        .resizable()
        .scaledToFit()
        .clipShape(outline)
        .overlay { outline.strokeBorder(Color(.separator), lineWidth: pixelLength) }
        .accessibilityHidden(true)
        .overlay(alignment: .topLeading) {
          Text("Organization Card")
            .font(.title3.bold())
            .foregroundStyle(.black)
            .lineLimit(1)
            .minimumScaleFactor(CardAccessNumberGuidanceLayout.minimumTextScale)
            .padding(CardAccessNumberGuidanceLayout.contentSpacing)
        }
    }
  }
#endif
