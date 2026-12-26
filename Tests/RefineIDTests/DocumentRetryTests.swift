// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import CardCore
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct DocumentRetryTests {
    private static func choice(_ insertion: LocalInsertion, token: PublishedCardSlot)
      -> DocumentChoice
    {
      DocumentChoice(publication: token, holderLine: "Example", documentID: insertion.documentID)
    }

    private static func report(_ pin1: RetryProbeOutcome) throws -> CredentialProbeReport {
      let full = try #require(RetryCount(attemptsRemaining: RetryCount.pristineAllowance))
      return CredentialProbeReport(
        pin1: pin1, pin2: .remaining(full), puk: .remaining(full),
        numbering: .citizen)
    }

    @Test
    internal func selectionRestoresOnlyTheChosenInsertion() throws {
      let registry = DocumentRegistry()
      let health = CredentialRetryHealth()
      let selection = CardSelection(registry: registry, health: health)
      let first = DocumentRegistryTests.antenna("First")
      let second = DocumentRegistryTests.antenna("Second")
      let left = PublishedCardSlot(tokenID: "left", slotName: first.slotName)
      let right = PublishedCardSlot(tokenID: "right", slotName: second.slotName)
      registry.replace([first, second])
      registry.publish([left, right])
      selection.show([Self.choice(first, token: left), Self.choice(second, token: right)])
      #expect(selection.retries == nil)
      selection.choose(first.documentID)
      let initial = try #require(selection.retries)
      health.receive(try Self.report(.locked), from: initial)
      health.openedForCard = true
      #expect(health.recovery == .resetPin1)
      selection.choose(second.documentID)
      let other = try #require(selection.retries)
      #expect(health.level == nil)
      #expect(!health.openedForCard)
      health.receive(try Self.report(.invalidated), from: other)
      health.markChange(from: other)
      selection.choose(first.documentID)
      health.receive(nil, from: other)
      health.markChange(from: other)
      #expect(health.level == .critical)
      #expect(health.openedForCard)
      #expect(!health.pin2RequiresChangeBeforeSigning)
      selection.choose(nil)
      #expect(health.report == nil)
      selection.choose(second.documentID)
      #expect(health.pin2RequiresChangeBeforeSigning)
      #expect(!health.openedForCard)
      health.invalidate(initial)
      #expect(health.pin2RequiresChangeBeforeSigning)
      selection.choose(first.documentID)
      #expect(health.report == nil)
      #expect(health.level == nil)
      #expect(health.openedForCard)
    }

    @Test
    internal func anInconclusiveReadKeepsAnObservedInitialPinWarning() throws {
      let owner = LocalRetryState(publication: nil) {
        // No registry is needed for this projection.
      }
      let health = CredentialRetryHealth()
      health.select(owner)
      health.markChange(from: owner)
      health.receive(nil, from: owner)
      #expect(health.pin2RequiresChangeBeforeSigning)
      let counter = try #require(RetryCount(attemptsRemaining: RetryFloor.minimumAttemptsToProceed))
      let available = RetryProbeOutcome.remaining(counter)
      for record in [PinChangeRecord.unreadable, .changed] {
        let report = CredentialProbeReport(
          pin1: .locked, pin2: available, puk: available, numbering: .estonian2025,
          pin2ChangeRecord: record)
        health.receive(report, from: owner)
        #expect(health.level == .critical)
        #expect(health.pin2RequiresChangeBeforeSigning == (record != .changed))
        #expect(health.report?.pin2RequiresChangeBeforeSigning == (record != .changed))
      }
    }

    @Test
    internal func estonianProfilesRequireTheLiveApplication() throws {
      let registry = DocumentRegistry()
      let insertion = DocumentRegistryTests.antenna("First")
      registry.replace([insertion])
      let document = insertion.documentID
      registry.publish([PublishedCardSlot(tokenID: "one", slotName: insertion.slotName)])
      let state = try #require(registry.reader.retries(for: document))
      #expect(registry.documents[document]?.kind == .unrecognized)
      state.record(try Self.report(.verified))
      #expect(registry.documents[document]?.kind == .unrecognized)
      for (numbering, expected) in [
        (CredentialReferenceSet.estonian2018, DocumentKind.estonianId2018),
        (.estonian2025, .estonianId2025),
      ] {
        state.record(
          CredentialProbeReport(
            pin1: .verified, pin2: .locked, puk: .noInformation, numbering: numbering))
        #expect(registry.documents[document]?.kind == expected)
        #expect(registry.documents[document]?.readiness.canSign == false)
        state.record(nil)
        #expect(registry.documents[document]?.kind == expected)
        #expect(registry.documents[document]?.source.maintenance == .managePins)
        #expect(registry.documents[document]?.readiness.canAuthenticate == false)
        #expect(registry.documents[document]?.readiness.canSign == false)
      }
      registry.publish([])
      #expect(registry.documents[document]?.kind == .unrecognized)
    }

    @Test
    internal func withdrawalAndReplacementRevokeOutstandingResults() throws {
      let registry = DocumentRegistry()
      let health = CredentialRetryHealth()
      let selection = CardSelection(registry: registry, health: health)
      let first = DocumentRegistryTests.antenna("Reader")
      let identity = PublishedCardSlot(tokenID: "identity", slotName: first.slotName)
      registry.replace([first])
      registry.publish([identity])
      selection.show([Self.choice(first, token: identity)])
      let initial = try #require(selection.retries)
      health.receive(try Self.report(.locked), from: initial)
      registry.publish([identity, .activation(first.slotName)])
      #expect(health.report == nil)
      #expect(selection.retries == nil)
      registry.publish([identity])
      let renewed = try #require(selection.retries)
      #expect(renewed !== initial)
      health.markChange(from: initial)
      #expect(!health.pin2RequiresChangeBeforeSigning)
      health.receive(try Self.report(.locked), from: renewed)
      let next = LocalInsertion(observation: first.observation)
      registry.replace([next])
      #expect(health.level == nil)
      registry.publish([])
      registry.publish([identity])
      selection.show([Self.choice(next, token: identity)])
      let replacement = try #require(selection.retries)
      #expect(replacement !== renewed)
      health.receive(try Self.report(.locked), from: renewed)
      #expect(health.report == nil)
      #expect(health.recovery == nil)
    }

    @Test
    internal func onlyLiveLeavesAndIndependentUsableKeysBecomeReady() throws {
      let registry = DocumentRegistry()
      let health = CredentialRetryHealth()
      let selection = CardSelection(registry: registry, health: health)
      let history = try #require(FineidCardModel.gemaltoMultiAppV42.contactAtrs.first)
        .historicalBytes
      let card = LocalInsertion(
        observation: ReaderSlotObservation(
          name: "Reader", state: .validCard,
          answerToReset: Data([0x3B, UInt8(history.count)] + history)))
      let token = PublishedCardSlot(tokenID: "identity", slotName: card.slotName)
      registry.replace([card])
      registry.publish([token])
      selection.show([Self.choice(card, token: token)])
      let owner = try #require(selection.retries)
      let leaf = try MockCardCertificate.makeCertificate()
      let inventory = try #require(
        PublishedIdentityName.identity(leaves: [leaf, leaf])?.certificates)
      owner.certificates = inventory
      health.receive(try Self.report(.verified), from: owner)
      let current = try #require(registry.documents[card.documentID])
      #expect(current.certificates?.auth?.leafDER == leaf)
      #expect(health.level == nil)
      #expect(current.readiness.canAuthenticate)
      #expect(!current.readiness.canSign)
      health.receive(try Self.report(.locked), from: owner)
      #expect(registry.documents[card.documentID]?.readiness.canAuthenticate == false)
      registry.publish([.activation(card.slotName)])
      #expect(registry.documents[card.documentID]?.certificates == nil)
      #expect(registry.documents[card.documentID]?.readiness.canActivate == true)
      let another = try MockCardCertificate.makeCertificate()
      #expect(PublishedIdentityName.identity(leaves: [leaf, another])?.certificates == nil)
    }
  }
#endif
