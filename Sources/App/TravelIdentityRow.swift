// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  internal struct TravelIdentityRow: View {
    internal let name: String
    internal let reader: TravelIdentity?

    @State private var displayed: TravelIdentity?

    internal var body: some View {
      MenuRow(name, systemImage: "person", tint: .accentColor) {
        DisclosureChevron()
      }
      .titleIdentifier(reader == nil ? "identityStatus" : "readerCardHolder")
      .contentShape(Rectangle())
      .onTapGesture(perform: open)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction(.default, open)
      .sheet(
        isPresented: Binding(
          get: { displayed != nil },
          set: { if !$0 { displayed = nil } }
        )
      ) {
        if let displayed { TravelIdentityView(identity: displayed) }
      }
    }

    private func open() {
      let identity = reader ?? TravelIdentity.saved(name: name)
      guard identity.isCurrent else { return }
      displayed = identity
    }
  }
#endif
