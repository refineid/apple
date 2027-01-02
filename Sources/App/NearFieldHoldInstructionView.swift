// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import SwiftUI

  /// The system sheet carries the instruction and can overlap the illustration.
  internal struct NearFieldHoldInstructionView: View {
    internal let kind: ContactlessCardKind

    internal var body: some View {
      illustration
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
