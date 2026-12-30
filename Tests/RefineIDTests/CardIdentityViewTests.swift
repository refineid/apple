// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import Foundation
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  @Suite
  internal struct CardIdentityViewTests {
    private static let maxPersonNameLength = 54

    @Test
    @MainActor
    internal func fiftyFourCharacterNameInCardIdentitySection() {
      let longName = "MÖTTÖNEN-KUMPULAINEN-AALTONEN VELI-MATTI-ANTERO-KALEVI"
      #expect(longName.count == Self.maxPersonNameLength)

      #if os(iOS)
        let heading = TravelIdentityRow(name: longName, identifier: "identityStatus")
        _ = heading.body
        #expect(heading.name == longName)
      #else
        var didRemove = false
        let section = CardIdentitySection(holder: longName) {
          didRemove = true
        }
        _ = section.body
        #expect(section.holder == longName)
        section.onRemove()
        #expect(didRemove)
      #endif
    }

    #if REFINEID_LOCAL_CARD && os(iOS)
      @Test
      @MainActor
      internal func fiftyFourCharacterNameInCardReaderIdentitySection() {
        let longName = "MÖTTÖNEN-KUMPULAINEN-AALTONEN VELI-MATTI-ANTERO-KALEVI"
        #expect(longName.count == Self.maxPersonNameLength)

        let section = CardReaderIdentitySection(holders: [
          TravelIdentity(name: longName, source: .nameOnly)
        ])
        _ = section.body
        #expect(section.holders.first?.name == longName)
      }
    #endif

    @Test
    @MainActor
    internal func rappPairingViewRendersCardRemoteAccess() {
      let pairingView = RappPairingView()
      _ = pairingView.body
    }
  }
#endif
