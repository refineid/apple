// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import SwiftUI

  /// Reader names without a travel page use the same heading as a verified card.
  internal struct CardReaderIdentitySection: View {
    internal let holders: [TravelIdentity]

    internal var body: some View {
      ForEach(holders, id: \.identifier) { holder in
        TravelIdentityRow(name: holder.name, identifier: "readerCardHolder")
      }
    }
  }
#endif
