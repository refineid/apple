// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct ActivationBindingTests {
  #if os(macOS)
    private static func citizen(_ name: String) throws -> LocalInsertion {
      let history = try #require(FineidCardModel.gemaltoMultiAppV42.contactAtrs.first)
        .historicalBytes
      return LocalInsertion(
        observation: ReaderSlotObservation(
          name: name, state: .validCard,
          answerToReset: Data([0x3B, UInt8(history.count)] + history)))
    }

    @Test
    internal func signingFollowsTheLivePin2ReadingAcrossPublicationChanges() throws {
      let registry = DocumentRegistry()
      let selection = CardSelection(registry: registry)
      let card = try Self.citizen("Reader")
      let token = PublishedCardSlot(tokenID: "one", slotName: card.slotName)
      registry.replace([card])
      registry.publish([token])
      selection.show([
        DocumentChoice(publication: token, holderLine: "Example", documentID: card.documentID)
      ])
      let state = try #require(selection.retries)
      #expect(!selection.permitsSigning)
      let allowed = try #require(RetryCount(attemptsRemaining: RetryFloor.minimumAttemptsToProceed))
      let reserved = try #require(RetryCount(attemptsRemaining: RetryCount.lowAttemptCeiling))
      let readings: [RetryProbeOutcome] = [
        .remaining(reserved), .locked, .noInformation, .remaining(allowed),
      ]
      for pin2 in readings {
        state.record(
          CredentialProbeReport(
            pin1: .locked, pin2: pin2, puk: .noInformation, numbering: .citizen))
        #expect(selection.permitsSigning == (pin2 == .remaining(allowed)))
      }
      state.record(nil)
      #expect(!selection.permitsSigning)
      registry.publish([])
      registry.publish([token])
      state.record(
        CredentialProbeReport(
          pin1: .verified, pin2: .verified, puk: .verified, numbering: .citizen))
      #expect(!selection.permitsSigning)
    }

    #if FEATURE_SCS
      @Test
      internal func scsExchangesRejectCancellationAndReplacement() throws {
        let registry = DocumentRegistry()
        let selection = CardSelection(registry: registry)
        let demo = DemoMode()
        let card = try Self.citizen("Reader")
        let token = PublishedCardSlot(tokenID: "one", slotName: card.slotName)
        func exchange() -> ScsCardExchange {
          ScsCardExchange(
            card: CardRequest(selection: selection, demo: demo),
            cancellation: ScsPromptCancellationToken())
        }
        #expect(exchange().binding == nil)
        registry.replace([card])
        registry.publish([token])
        selection.show([
          DocumentChoice(publication: token, holderLine: "Example", documentID: card.documentID)
        ])
        let first = exchange()
        let original = try #require(first.binding)
        #expect(exchange().binding == original)
        first.cancellation.cancel()
        #expect(first.binding == nil)
        let next = exchange()
        registry.publish([])
        registry.publish([token])
        #expect(next.binding == nil)
        let reissued = try #require(exchange().binding)
        #expect(reissued != original)
        registry.publish([.activation(card.slotName)])
        #expect(exchange().binding == nil)
      }
    #endif

    @Test
    internal func aPinFormCannotFollowAnotherChoiceOrReissuedPublication() throws {
      let registry = DocumentRegistry()
      let selection = CardSelection(registry: registry)
      let demo = DemoMode()
      let first = try Self.citizen("First")
      let second = try Self.citizen("Second")
      let one = PublishedCardSlot(tokenID: "one", slotName: first.slotName)
      let two = PublishedCardSlot(tokenID: "two", slotName: second.slotName)
      registry.replace([first, second])
      registry.publish([one, two])
      selection.show([
        DocumentChoice(publication: one, holderLine: "First", documentID: first.documentID),
        DocumentChoice(publication: two, holderLine: "Second", documentID: second.documentID),
      ])
      let unchosen = CardRequest(selection: selection, demo: demo)
      #expect(!unchosen.permits(.managePins))
      selection.choose(first.documentID)
      #expect(!unchosen.permits(.managePins))
      let request = CardRequest(selection: selection, demo: demo)
      #expect(request.permits(.managePins))
      #expect(!request.permits(.activate))
      selection.choose(second.documentID)
      #expect(!request.isCurrent)
      #expect(!request.permits(.managePins))
      selection.choose(first.documentID)
      #expect(!request.permits(.managePins))
      selection.choose(second.documentID)
      let other = CardRequest(selection: selection, demo: demo)
      registry.publish([one])
      registry.publish([one, two])
      #expect(!other.permits(.managePins))
      #expect(CardRequest(selection: selection, demo: demo).permits(.managePins))
    }

    @Test
    internal func activationRequiresTheOriginalMintAndInsertion() throws {
      let registry = DocumentRegistry()
      let selection = CardSelection(registry: registry)
      let demo = DemoMode()
      let first = try Self.citizen("First")
      let second = try Self.citizen("Second")
      let event = PublishedCardSlot.activation(first.slotName)
      registry.replace([first, second])
      registry.publish([event])
      let request = CardRequest(selection: selection, demo: demo)
      #expect(request.permits(.activate))
      #expect(!request.permits(.managePins))
      registry.publish([event, .activation(second.slotName)])
      #expect(!request.permits(.activate))
      registry.publish([event])
      #expect(!request.permits(.activate))
      let fresh = CardRequest(selection: selection, demo: demo)
      #expect(fresh.permits(.activate))
      registry.replace([second])
      registry.replace([try Self.citizen(first.slotName), second])
      registry.publish([.activation(first.slotName)])
      #expect(!fresh.permits(.activate))
      #expect(CardRequest(selection: selection, demo: demo).permits(.activate))
    }
  #endif

  @Test
  internal func activationFollowsOnlyTheOriginalInsertion() throws {
    let registry = DocumentRegistry()
    let history = try #require(FineidCardModel.thalesMultiAppV50.contactAtrs.first).historicalBytes
    let observation = ReaderSlotObservation(
      name: "First", state: .validCard, answerToReset: Data([0x3B, UInt8(history.count)] + history))
    let first = LocalInsertion(observation: observation)
    let other = DocumentRegistryTests.antenna("Other")
    let replacement = LocalInsertion(observation: observation)
    let event = PublishedCardSlot.activation(first.slotName)
    let identity = PublishedCardSlot(tokenID: "ready", slotName: other.slotName)
    registry.publish([event, identity])
    registry.replace([first, other])
    let document = try #require(registry.documents[first.documentID])
    #expect(document.lifecycle == .awaitingActivation)
    #expect(document.readiness.canActivate)
    #expect(!document.readiness.canAuthenticate)
    #expect(!document.readiness.canSign)
    #expect(document.certificates == nil)
    #expect(registry.publishedIDs == [identity.tokenID])
    #expect(registry.activationDocument(in: first.slotName) == first.documentID)
    registry.replace([replacement, other])
    registry.publish([event, identity])
    #expect(registry.activations.isEmpty)
    #expect(registry.documents[replacement.documentID]?.lifecycle == .unresolved)
    #expect(registry.publishedIDs == [identity.tokenID])
    registry.publish([event, .activation(first.slotName), identity])
    registry.removed(tokenID: event.tokenID)
    #expect(registry.activationDocument(in: first.slotName) == replacement.documentID)
    registry.replace([other])
    #expect(registry.activations.isEmpty)
    #expect(registry.publishedIDs == [identity.tokenID])
  }

  @Test
  internal func aConfirmedVacancyRetiresAnUnmatchedActivation() {
    let registry = DocumentRegistry()
    let old = PublishedCardSlot.activation("First")
    registry.publish([old])
    let empty = ReaderSlotObservation(name: old.slotName, state: .empty, answerToReset: nil)
    registry.observe([empty], slots: [:])
    let next = DocumentRegistryTests.antenna(old.slotName)
    registry.replace([next])
    registry.publish([old])
    #expect(registry.activations.isEmpty)
    registry.publish([.activation(old.slotName)])
    #expect(registry.activationDocument(in: old.slotName) == next.documentID)
  }

  @Test
  internal func aReplayedMintCannotClaimAnotherInsertion() {
    let registry = DocumentRegistry()
    let old = PublishedCardSlot.activation("First")
    registry.replace([DocumentRegistryTests.antenna(old.slotName)])
    registry.publish([old])
    registry.publish([])
    registry.replace([DocumentRegistryTests.antenna(old.slotName)])
    registry.publish([old])
    #expect(registry.activations.isEmpty)
  }

  @Test
  internal func aFreshMintWaitsForTheReplacementHandle() {
    let old = DocumentRegistryTests.antenna("First")
    let replacement = DocumentRegistryTests.antenna(old.slotName)
    let registry = DocumentRegistry(
      isCurrent: { _, card in card == replacement },
      activationChanged: { _ in
        // No live UI in this fixture.
      })
    let mint = PublishedCardSlot.activation(old.slotName)
    registry.replace([old])
    registry.publish([mint])
    #expect(registry.activations.isEmpty)
    registry.replace([replacement])
    #expect(registry.activations == [mint.tokenID: replacement])
  }

  @Test
  internal func aResetAndAnEarlyMintRespectActivationOwnership() {
    let registry = DocumentRegistry()
    let first = DocumentRegistryTests.antenna("First")
    let replacement = DocumentRegistryTests.antenna(first.slotName)
    let old = PublishedCardSlot.activation(first.slotName)
    registry.replace([first])
    registry.publish([old])
    registry.replace([])
    #expect(registry.activations.isEmpty)
    registry.replace([first])
    #expect(registry.activationDocument(in: first.slotName) == first.documentID)
    registry.replace([])
    let fresh = PublishedCardSlot.activation(first.slotName)
    registry.publish([old, fresh])
    registry.replace([])
    registry.replace([replacement])
    #expect(registry.activations == [fresh.tokenID: replacement])
    registry.removed(tokenID: old.tokenID)
    #expect(registry.activationDocument(in: replacement.slotName) == replacement.documentID)
  }

  @Test
  internal func anActivationEventSuppressesConflictingIdentityAndPrompt() {
    let registry = DocumentRegistry()
    let insertion = DocumentRegistryTests.antenna("First")
    registry.replace([insertion])
    let event = PublishedCardSlot.activation(insertion.slotName)
    let identity = PublishedCardSlot(tokenID: "conflict", slotName: insertion.slotName)
    registry.receive([ScopedDriverAsk(slotName: insertion.slotName, ask: .cardAccessNumber)])
    registry.publish([identity, event])
    #expect(registry.publishedIDs.isEmpty)
    #expect(registry.prompts.isEmpty)
    registry.removed(tokenID: identity.tokenID)
    #expect(registry.prompts.isEmpty)
    #expect(registry.activationDocument(in: insertion.slotName) == insertion.documentID)
  }
}
