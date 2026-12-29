// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct DocumentRegistryTests {
  internal static func antenna(_ name: String) -> LocalInsertion {
    let emptyContactless = WireHex.data("3B80800101")
    return LocalInsertion(
      observation: ReaderSlotObservation(
        name: name, state: .validCard, answerToReset: emptyContactless))
  }

  @Test
  internal func acquiringASessionRechecksTheOriginalHandle() {
    let first = Self.antenna("First")
    let next = Self.antenna(first.slotName)
    let slot = SmartCardAdapter.SmartCardAdapterSlot(insertion: first, anchor: first.documentID)
    var live = first.documentID
    let valid = { (handle: DocumentID) in handle == live }
    #expect(slot.acquire(first, open: { _ in live }, valid: valid) == first.documentID)
    #expect(slot.acquire(next, open: { _ in live }, valid: valid) == nil)
    let raced = slot.acquire(
      first,
      open: { _ in
        live = next.documentID
        return live
      }, valid: valid)
    #expect(raced == nil)
  }

  @Test
  internal func builtInNfcDoesNotChangeTheReaderCatalog() {
    let registry = DocumentRegistry()
    let external = Self.antenna("External")
    registry.replace([external, Self.antenna(CardTransport.nearFieldSlotMarker)])
    #expect(registry.bindings == [external.slotName: external.documentID])
  }

  @Test
  internal func aDelayedClearCannotRemoveAnotherPrompt() {
    let registry = DocumentRegistry()
    let first = Self.antenna("First")
    let second = Self.antenna("Second")
    let can = ScopedDriverAsk(slotName: first.slotName, ask: .cardAccessNumber)
    let contact = ScopedDriverAsk(slotName: second.slotName, ask: .cardSlot)
    registry.receive([can, contact])
    registry.replace([first, second])
    #expect(registry.prompts == [first.slotName: can, second.slotName: contact])
    #expect(registry.documents.count == 2)
    #expect(registry.binding(for: .anyReader) == nil)
    registry.replace([second])
    #expect(registry.binding(for: .anyReader) == second.documentID)
    #expect(registry.prompts == [second.slotName: contact])
    registry.receive([contact])
    #expect(registry.prompts == [second.slotName: contact])
    #expect(registry.documents[first.documentID] == nil)
  }

  @Test
  internal func anIdenticalReplacementCannotInheritThePromptOrBinding() {
    let registry = DocumentRegistry()
    let first = Self.antenna("Antenna")
    let next = Self.antenna(first.slotName)
    let old = ScopedDriverAsk(slotName: first.slotName, ask: .cardAccessNumber)
    registry.replace([first])
    registry.receive([old])
    #expect(registry.prompts[first.slotName] == old)
    registry.replace([next])
    registry.receive([old])
    #expect(registry.prompts.isEmpty)
    #expect(registry.binding(for: .slot(first.slotName)) == next.documentID)
    #expect(registry.candidate(for: first.documentID) == nil)
    let fresh = ScopedDriverAsk(slotName: next.slotName, ask: .cardSlot)
    registry.receive([old, fresh])
    #expect(registry.prompts[next.slotName] == fresh)
    registry.receive([])
    #expect(registry.prompts.isEmpty)
  }

  @Test
  internal func firstEventsMayPrecedeNewReadersAfterAnEmptyScan() {
    let registry = DocumentRegistry()
    let first = Self.antenna("First")
    let second = Self.antenna("Second")
    let identity = PublishedCardSlot(tokenID: "fresh", slotName: first.slotName)
    let prompt = ScopedDriverAsk(slotName: second.slotName, ask: .cardAccessNumber)
    registry.replace([Self.antenna("Previous")])
    registry.replace([])
    registry.publish([identity])
    registry.receive([prompt])
    registry.replace([first, second])
    #expect(registry.publishedIDs == [identity.tokenID])
    #expect(registry.prompts[second.slotName] == prompt)
  }

  @Test
  internal func anEmptyScanRetiresEarlierUnmatchedEvents() {
    let registry = DocumentRegistry()
    let next = Self.antenna("First")
    let token = PublishedCardSlot(tokenID: "previous", slotName: next.slotName)
    let prompt = ScopedDriverAsk(slotName: next.slotName, ask: .cardAccessNumber)
    registry.publish([token])
    registry.receive([prompt])
    registry.replace([])
    registry.replace([next])
    #expect(registry.publishedIDs.isEmpty)
    #expect(registry.prompts.isEmpty)
    registry.publish([])
    #expect(registry.prompts.isEmpty)
  }

  @Test
  internal func aKnownVacancyRetiresDelayedEventsUntilWithdrawal() {
    let registry = DocumentRegistry()
    let first = Self.antenna("First")
    let next = Self.antenna(first.slotName)
    let old = PublishedCardSlot(tokenID: "previous", slotName: first.slotName)
    let prompt = ScopedDriverAsk(slotName: first.slotName, ask: .cardAccessNumber)
    registry.publish([old])
    registry.replace([first])
    #expect(registry.publishedIDs == [old.tokenID])
    registry.publish([])
    registry.replace([])
    registry.publish([old])
    registry.receive([prompt])
    registry.replace([next])
    #expect(registry.publishedIDs.isEmpty)
    #expect(registry.prompts.isEmpty)
    registry.publish([])
    #expect(registry.prompts.isEmpty)
    registry.publish([old])
    #expect(registry.publishedIDs == [old.tokenID])
  }

  @Test
  internal func aLatePublicationCannotMigrateToAnotherInsertion() {
    let registry = DocumentRegistry()
    let first = Self.antenna("First")
    let next = Self.antenna(first.slotName)
    let old = PublishedCardSlot(tokenID: "previous", slotName: first.slotName)
    registry.replace([first])
    registry.publish([old])
    #expect(registry.documents[first.documentID]?.lifecycle == .ready)
    registry.replace([next])
    registry.publish([old])
    #expect(registry.documents[next.documentID]?.lifecycle == .unresolved)
    #expect(registry.publishedIDs.isEmpty)
    #expect(registry.publishedSlots.isEmpty)
    registry.removed(tokenID: old.tokenID)
    registry.publish([old])
    #expect(registry.documents[next.documentID]?.lifecycle == .ready)
    registry.publish([])
    #expect(registry.documents[next.documentID]?.lifecycle == .unresolved)
    #expect(registry.publishedIDs.isEmpty)
    #expect(registry.publishedSlots.isEmpty)
  }

  @Test
  internal func clearingTravelDataInvalidatesOutstandingReads() {
    let model = TravelDocumentModel()
    let before = model.lifetime
    model.clearAll()
    #expect(before != model.lifetime)
  }

  @Test
  internal func ambiguousOrProbingSlotsCannotBeSelected() {
    let registry = DocumentRegistry()
    let first = Self.antenna("Antenna")
    let second = Self.antenna(first.slotName)
    let probing = LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Probing", state: .probing, answerToReset: nil))
    registry.replace([first, second, probing])
    #expect(registry.documents.isEmpty)
    #expect(registry.binding(for: .anyReader) == nil)
  }

  @Test
  internal func sameSlotTravelReplacementDropsOnlyItsOwnState() {
    let model = TravelDocumentModel()
    let first = Self.antenna("First")
    let other = Self.antenna("Second")
    let before = [first, other]
    let after = [Self.antenna(first.slotName), other]
    for pair in [before, after] {
      let tabs = pair.compactMap { insertion in
        TravelTab.from(insertion: insertion, printedSerial: nil, documentNumber: nil)
      }
      model.applyAttachedSlots(tabs, preferredSlotName: first.slotName)
      model.selectedSlotName = first.slotName
      #expect(model.cardAccessNumber.isEmpty)
      model.cardAccessNumber = "123456"
      model.selectedSlotName = other.slotName
      if pair == after { #expect(model.cardAccessNumber == "654321") }
      model.cardAccessNumber = "654321"
    }
  }

  #if os(macOS)
    @Test
    internal func signingRequiresAMatchingLivePublication() {
      let registry = DocumentRegistry()
      let selection = CardSelection(registry: registry)
      let first = Self.antenna("First")
      let second = Self.antenna("Second")
      let identity = PublishedCardSlot(tokenID: "one", slotName: first.slotName)
      registry.replace([first, second])
      registry.publish([identity])
      selection.show([
        DocumentChoice(publication: identity, holderLine: "Example", documentID: first.documentID)
      ])
      #expect(selection.requestDocument == first.documentID)
      registry.publish([identity, .activation(second.slotName)])
      #expect(!selection.permitsSigning)
      registry.publish([identity])
      registry.replace([Self.antenna(first.slotName)])
      #expect(selection.requestDocument == nil)
      selection.show([])
      #expect(selection.requestDocument == nil)
    }

    @Test
    internal func aReissuedTokenDoesNotKeepTheOldChoice() {
      let selection = CardSelection()
      let publication = PublishedCardSlot(tokenID: "one", slotName: "First")
      let first = DocumentChoice(publication: publication, holderLine: "Example")
      let next = DocumentChoice(publication: publication, holderLine: "Example")
      let second = DocumentChoice(
        publication: PublishedCardSlot(tokenID: "two", slotName: "Second"), holderLine: "Example")
      selection.show([first, second])
      selection.choose(first.documentID)
      #expect(selection.chosenCard == first)
      selection.show([next, second])
      selection.choose(first.documentID)
      #expect(selection.target == .unchosen)
    }
  #endif
}

extension PublishedCardSlot {
  internal static func activation(_ slot: String) -> Self {
    Self(
      tokenID: CardTokenNamespace.tokenPrefix + ActivationTokenIdentity.instanceID(),
      slotName: slot)
  }
}

extension DocumentRegistry {
  internal convenience init() {
    self.init(
      isCurrent: { _, _ in true },
      activationChanged: { _ in
        // No live UI in this fixture.
      })
  }

  internal func replace(_ current: [LocalInsertion]) {
    let inventory = SmartCardAdapter.Inventory(
      names: current.map(\.slotName), observations: current.map(\.observation))
    replace(current, inventory: inventory)
  }

  internal func observe(
    _ readings: [ReaderSlotObservation], slots: [String: TKSmartCardSlot]
  ) {
    let scan = SmartCardAdapter.Inventory(names: readings.map(\.name), observations: readings)
    observe(scan, slots: slots)
  }
}
