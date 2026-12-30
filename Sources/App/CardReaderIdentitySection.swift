// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import SwiftUI

  /// The identity area for cards in an attached reader.
  ///
  /// The same person row NFC uses once an identity exists, without the
  /// removal button: the name comes from the card in the reader. A reader
  /// already named the holder, so CAN and PIN 1 do not appear here. The
  /// section appears once the holder's name is read, never as a wait.
  internal struct CardReaderIdentitySection: View {
    internal let holders: [TravelIdentity]

    internal var body: some View {
      ForEach(holders, id: \.identifier) { holder in
        TravelIdentityPreview(identity: holder)
        TravelIdentityRow(name: holder.name, reader: holder)
          .homeIdentity()
      }
    }
  }
#endif
