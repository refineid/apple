// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  @testable import CardCore
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct ReaderInventoryTests {
    @Test
    internal func aQuickRemovalWithdrawsBeforeResuming() {
      let gate = RemoteUseAvailability.ReaderPriorityGate()
      #expect(gate.blocksPhone)
      var changes: [Bool] = []
      gate.update(blocked: false) { changes.append($0) }
      gate.interrupt()
      #expect(gate.blocksPhone)
      gate.beginScan()
      gate.update(blocked: false) { changes.append($0) }
      gate.update(blocked: false) { changes.append($0) }
      #expect(changes == [false, true, false])
      #expect(!gate.blocksPhone)
      gate.interrupt()
      gate.beginScan()
      gate.update(blocked: false) { _ in gate.interrupt() }
      #expect(gate.blocksPhone)
    }

    @Test
    internal func aStaleEmptyScanCannotClearAReaderThatCameAndWent() {
      let gate = RemoteUseAvailability.ReaderPriorityGate()
      var changes: [Bool] = []
      gate.update(blocked: false) { changes.append($0) }
      gate.topologyChanged(from: [], to: [CardTransport.nearFieldSlotMarker])
      #expect(!gate.blocksPhone)
      gate.beginScan()
      gate.topologyChanged(from: [], to: ["Reader"])
      gate.topologyChanged(from: ["Reader"], to: [])
      gate.update(blocked: false) { changes.append($0) }
      #expect(gate.blocksPhone)
      #expect(changes == [false])
      gate.beginScan()
      gate.update(blocked: false) { changes.append($0) }
      #expect(changes == [false, true, false])
    }

    @Test(arguments: [
      ReaderSlotObservation.State.probing, .muteCard, .validCard, .missing,
    ])
    internal func anUnresolvedSlotDisplacesThePhone(_ state: ReaderSlotObservation.State) throws {
      let registry = RemoteDocumentReaderTests.emptyRegistry()
      let offer = try RemoteDocumentReaderTests.Offer()
      offer.present(to: registry)
      let original = try #require(registry.documents.keys.first)
      let slot = ReaderSlotObservation(name: "Reader", state: state, answerToReset: nil)
      registry.observe([slot], slots: [:])
      #expect(registry.phone == nil)
      #expect(registry.documents.isEmpty)
      offer.present(to: registry)
      #expect(registry.documents.isEmpty)
      registry.observe([], slots: [:])
      #expect(registry.documents.isEmpty)
      offer.present(to: registry)
      let fresh = try #require(registry.documents.keys.first)
      #expect(fresh != original)
    }

    @Test
    internal func aPhoneNeedsACompleteUnambiguousInventory() throws {
      let registry = DocumentRegistry()
      let offer = try RemoteDocumentReaderTests.Offer()
      offer.present(to: registry)
      #expect(registry.phone == nil)
      let empty = ReaderSlotObservation(name: "Reader", state: .empty, answerToReset: nil)
      let clear = SmartCardAdapter.Inventory(names: [empty.name], observations: [empty])
      #expect(SmartCardAdapter.Inventory.unavailable.attachment == .unknown)
      #expect(clear.attachment == .connected)
      for scan in [
        SmartCardAdapter.Inventory.unavailable,
        SmartCardAdapter.Inventory(names: [empty.name], observations: []),
        SmartCardAdapter.Inventory(names: [empty.name, empty.name], observations: [empty]),
        SmartCardAdapter.Inventory(names: [empty.name], observations: [empty, empty]),
        SmartCardAdapter.Inventory(names: ["Other"], observations: [empty]),
      ] {
        #expect(scan.attachment != .disconnected)
        registry.observe(clear, slots: [:])
        offer.present(to: registry)
        let previous = try #require(registry.documents.keys.first)
        registry.retainPhone()
        registry.observe(scan, slots: [:])
        #expect(registry.phone == nil)
        offer.present(to: registry)
        #expect(registry.documents.isEmpty)
        registry.observe(clear, slots: [:])
        #expect(registry.documents.isEmpty)
        offer.present(to: registry)
        #expect(registry.documents[previous] == nil)
        #expect(registry.phone != nil)
      }
    }

    @Test
    internal func builtInNfcDoesNotCompeteWithAnExternalReader() throws {
      let registry = RemoteDocumentReaderTests.emptyRegistry()
      let offer = try RemoteDocumentReaderTests.Offer()
      offer.present(to: registry)
      let previous = try #require(registry.documents.keys.first)
      let field = ReaderSlotObservation(
        name: CardTransport.nearFieldSlotMarker, state: .probing, answerToReset: nil)
      registry.observe([field], slots: [:])
      #expect(registry.documents[previous] != nil)
      #expect(registry.allowsPhone)
    }
  }
#endif
