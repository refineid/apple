// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  internal struct TravelIdentityRow: View {
    internal let name: String
    internal let reader: TravelIdentity?

    @State private var displayed: TravelIdentityPresentation?

    internal var body: some View {
      let summary = (reader ?? TravelIdentity.saved(name: name)).summary
      let heading = summary?.details.heading ?? ""
      MenuRow(heading.isEmpty ? name : heading, systemImage: "person", tint: .accentColor) {
        DisclosureChevron()
      }
      .titleIdentifier(reader == nil ? "identityStatus" : "readerCardHolder")
      .contentShape(Rectangle())
      .onTapGesture(perform: open)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction(.default, open)
      .travelPresentation(item: $displayed) { opening in
        TravelIdentityView(opening: opening)
      }
    }

    private func open() {
      let identity = reader ?? TravelIdentity.saved(name: name)
      guard identity.isCurrent else { return }
      displayed = TravelIdentityPresentation(identity: identity)
    }
  }
#endif
