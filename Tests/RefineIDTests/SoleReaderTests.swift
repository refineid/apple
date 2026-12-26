// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct SoleReaderTests {
  @Test
  internal func soleReaderExpiresOnReplacementOrAmbiguity() throws {
    let registry = DocumentRegistry()
    let card = DocumentRegistryTests.antenna("First")
    registry.replace([card])
    let original = try #require(registry.soleReader)
    registry.replace([card, DocumentRegistryTests.antenna(CardTransport.nearFieldSlotMarker)])
    #expect(registry.accepts(original))
    registry.replace([card, DocumentRegistryTests.antenna("Second")])
    #expect(registry.soleReader == nil)
    registry.replace([card])
    #expect(!registry.accepts(original))
    let fresh = try #require(registry.soleReader)
    registry.replace([DocumentRegistryTests.antenna(card.slotName)])
    #expect(!registry.accepts(fresh))
    #expect(registry.accepts(registry.soleReader))
  }

  @Test
  internal func soleReaderRequiresCompleteInventoryAndLiveAnchor() throws {
    var live = true
    let registry = DocumentRegistry(
      isCurrent: { _, _ in live },
      activationChanged: { _ in
        // No live UI in this fixture.
      })
    let card = DocumentRegistryTests.antenna("First")
    registry.replace([card])
    let original = try #require(registry.soleReader)
    live = false
    #expect(!registry.accepts(original))
    live = true
    let names = [card.slotName, "Second"]
    registry.replace([card], inventory: .init(names: names, observations: [card.observation]))
    #expect(registry.soleReader == nil)
    for state in [ReaderSlotObservation.State.muteCard, .probing] {
      let other = ReaderSlotObservation(name: "Second", state: state, answerToReset: nil)
      registry.replace(
        [card], inventory: .init(names: names, observations: [card.observation, other]))
      #expect(registry.soleReader == nil)
    }
    registry.replace([card])
    #expect(!registry.accepts(original))
    registry.replace([])
    #expect(registry.soleReader == nil)
  }
}
