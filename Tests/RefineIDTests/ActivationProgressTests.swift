// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct ActivationProgressTests {
  @Test
  internal func neitherPartialActivationPublishesKeysAndCompletionNeedsANewToken() throws {
    for pin1 in [true, false] {
      let registry = DocumentRegistry()
      let card = LocalInsertion(
        observation: ReaderSlotObservation(
          name: "Reader", state: .validCard, answerToReset: CardAnswers.thalesV50))
      let event = PublishedCardSlot.activation(card.slotName)
      registry.replace([card])
      registry.publish([event])
      let partial = CardActivationNeeds(pin1: pin1, pin2: !pin1)
      registry.recordActivation(partial, for: event.tokenID)
      let pending = try #require(registry.documents[card.documentID])
      #expect(registry.activationProgress[event.tokenID] == partial)
      #expect(pending.readiness.canActivate)
      #expect(!pending.readiness.canAuthenticate && !pending.readiness.canSign)
      #expect(pending.certificates == nil)
      registry.recordActivation(.init(pin1: false, pin2: false), for: event.tokenID)
      registry.recordActivation(partial, for: event.tokenID)
      let waiting = try #require(registry.documents[card.documentID])
      #expect(waiting.lifecycle == .unresolved)
      #expect(!waiting.readiness.canActivate)
      #expect(!waiting.readiness.canAuthenticate && !waiting.readiness.canSign)
      registry.publish([])
      #expect(registry.activationProgress.isEmpty)
    }
  }

  #if os(iOS)
    @Test
    internal func estonianInitialPin2IsNeverFactoryActivation() throws {
      let registry = DocumentRegistry()
      registry.replace([])
      let source = try #require(registry.setupSource)
      let evidence = DocumentRegistry.AntennaActivation(
        source: source, classification: .estonian, needs: .init(pin1: false, pin2: true),
        lengths: .notListed(numbering: .estonian2025))
      #expect(!registry.recordActivation(evidence))
      #expect(registry.activationTarget == nil)
    }

    @Test
    internal func clearingSetupRejectsLateActivationOnTheSameAntenna() throws {
      let registry = DocumentRegistry()
      registry.replace([])
      let source = try #require(registry.setupSource)
      let pending = DocumentRegistry.AntennaActivation(
        source: source, classification: .citizen(.presetActivationPin),
        needs: .init(pin1: true, pin2: true), lengths: .notListed(numbering: .citizen))
      registry.clearAntennaActivation()
      #expect(registry.setupSource != nil)
      #expect(!registry.recordActivation(pending))
      #expect(registry.activationTarget == nil)
    }

    @Test
    internal func activationTracksOneSourceAcrossDismissalAndReplacement() throws {
      let registry = DocumentRegistry()
      registry.replace([])
      let source = try #require(registry.setupSource)
      let pending = DocumentRegistry.AntennaActivation(
        source: source, classification: .citizen(.presetActivationPin),
        needs: .init(pin1: false, pin2: true), lengths: .notListed(numbering: .citizen))
      #expect(registry.recordActivation(pending))
      #expect(registry.pendingActivationNeeds == pending.needs)
      #expect(registry.activationTarget == .antenna(pending))
      registry.replace([])
      #expect(registry.activationTarget == .antenna(pending))
      let card = DocumentRegistryTests.antenna("Reader")
      registry.replace([card])
      #expect(registry.activationTarget == nil)
      let event = PublishedCardSlot.activation(card.slotName)
      registry.publish([event])
      let owner = try #require(registry.soleReader)
      #expect(registry.activationTarget == .reader(owner.revision))
      #expect(registry.pendingActivationNeeds == nil)
      let remaining = CardActivationNeeds(pin1: true, pin2: false)
      registry.recordActivation(remaining, for: event.tokenID)
      #expect(registry.pendingActivationNeeds == remaining)
      #expect(registry.publishedIDs.isEmpty)
      registry.publish([event])
      #expect(registry.pendingActivationNeeds == remaining)
      #expect(registry.activationTarget == .reader(owner.revision))
      registry.recordActivation(.init(pin1: false, pin2: false), for: event.tokenID)
      #expect(registry.activationTarget == nil)
      #expect(registry.awaitingReaderPublication)
      #expect(registry.publishedIDs.isEmpty)
      registry.replace([])
      #expect(!registry.awaitingReaderPublication)
      #expect(registry.activationTarget == nil)
      #expect(!registry.recordActivation(pending))
      registry.replace([DocumentRegistryTests.antenna(card.slotName)])
      registry.publish([event])
      #expect(registry.activationTarget == nil)
      registry.publish([.activation(card.slotName)])
      let next = try #require(registry.soleReader)
      #expect(next != owner)
      #expect(registry.activationTarget == .reader(next.revision))
      registry.recordActivation(remaining, for: event.tokenID)
      #expect(registry.pendingActivationNeeds == nil)
      #expect(registry.activationProgress.isEmpty)
      registry.publish([])
      #expect(registry.activationTarget == nil)
    }

    @Test
    internal func activationProgressCannotUpdateAnotherSelection() throws {
      let registry = DocumentRegistry()
      registry.replace([])
      let source = try #require(registry.setupSource)
      let initial = DocumentRegistry.AntennaActivation(
        source: source, classification: .organization, needs: .init(pin1: true, pin2: true),
        lengths: .notListed(numbering: .organization))
      #expect(registry.recordActivation(initial))
      #if REFINEID_LOCAL_CARD
        let route = registry.sessionRoute
        #expect(registry.antennaRegistration(on: route) == nil)
        let offer = registry.phoneSelection(on: route, hasAntenna: true) {
          Issue.record("An unactivated selection must not publish the saved identity")
          return nil
        }
        #expect(offer?.document == nil && offer?.cardTravel == nil)
        #expect(offer?.standalone != nil)
      #endif
      let remaining = CardActivationNeeds(pin1: false, pin2: true)
      #expect(registry.updateActivation(initial, remaining: remaining))
      let partial = try #require(registry.antennaActivation)
      #expect(partial.needs == remaining)
      let done = CardActivationNeeds(pin1: false, pin2: false)
      #expect(!registry.updateActivation(initial, remaining: done))
      #expect(registry.updateActivation(partial, remaining: done))
      #expect(registry.activationTarget == nil)
      #expect(!registry.updateActivation(partial, remaining: remaining))
    }
  #endif
}
