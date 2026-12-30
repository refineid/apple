// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  internal struct TravelIdentityRow: View {
    internal let name: String
    internal let isReader: Bool

    internal var body: some View {
      MenuRow(name, systemImage: "person", tint: .accentColor) { EmptyView() }
        .titleIdentifier(isReader ? "readerCardHolder" : "identityStatus")
    }
  }
#endif
