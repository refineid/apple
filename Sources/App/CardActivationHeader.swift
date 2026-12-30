// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// The activation form's title above its first group's header, the
/// activation PIN.
internal struct CardActivationHeader: View {
  /// The gap between the title and the group's header, wide enough that
  /// the title reads as the window's and not the group's.
  private static let titleSpacing: CGFloat = 28

  /// Whether the card is on the organization reference numbering.
  internal let isOrganizationCard: Bool

  internal var body: some View {
    VStack(alignment: .leading, spacing: Self.titleSpacing) {
      Self.title(isOrganizationCard: isOrganizationCard)
        .font(.title.bold())
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)
      Text("Activation PIN")
        .accessibilityAddTraits(.isHeader)
    }
  }

  internal static func title(isOrganizationCard: Bool) -> Text {
    isOrganizationCard
      ? Text("Organisation card activation")
      : Text("Identity card activation")
  }
}
