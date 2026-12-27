// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import SwiftUI

  /// What the holder sees behind the system NFC sheet during a hold.
  ///
  /// The system NFC sheet covers the lower portion of the screen, while
  /// the card illustration fills the top edge to edge. The instruction
  /// sentence is centered in the visible gap between the card illustration
  /// and the top of the system sheet.
  internal struct NearFieldHoldInstructionView: View {
    internal let kind: ContactlessCardKind

    internal var body: some View {
      GeometryReader { geometry in
        let cardHeight = NearFieldHoldLayout.cardHeight(containerWidth: geometry.size.width)

        VStack(spacing: 0) {
          illustration
            .frame(width: geometry.size.width, height: cardHeight, alignment: .top)

          Spacer(minLength: NearFieldHoldLayout.spacerMinLength)

          Text(NearFieldMeter.placement)
            .font(.body)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(NearFieldHoldLayout.minimumTextScale)
            .padding(.horizontal, NearFieldHoldLayout.textHorizontalPadding)

          Spacer(minLength: NearFieldHoldLayout.spacerMinLength)

          Color.clear
            .frame(height: NearFieldHoldLayout.nfcSheetBaseHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      // Keep the organization card's printed title clear of the status bar.
      .ignoresSafeArea(edges: kind == .personal ? .top : [])
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    @ViewBuilder private var illustration: some View {
      switch kind {
      case .organization:
        OrganizationCardIllustration()
      case .personal:
        Image(.specimenFinnishIdentityCard)
          .resizable()
          .scaledToFit()
          .accessibilityHidden(true)
      }
    }
  }
#endif
