// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Observation
  import os
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct ReaderHolderTests {
    private typealias Source = ReaderIdentityModeModel.HolderReadKey

    @Test
    internal func aRemintInvalidatesObservedFormsWithoutChangingTheSlot() throws {
      let registry = DocumentRegistry()
      let card = DocumentRegistryTests.antenna("Reader")
      let token = PublishedCardSlot(tokenID: "token", slotName: card.slotName)
      registry.replace([card])
      registry.publish([token])
      let invalidated = OSAllocatedUnfairLock(initialState: false)
      let form = withObservationTracking {
        registry.readerForm
      } onChange: {
        invalidated.withLock { $0 = true }
      }
      let first = try #require(form)
      registry.publish([])
      registry.publish([token])
      #expect(invalidated.withLock { $0 })
      #expect(registry.soleReader == first.reader)
      #expect(registry.readerForm != first)
    }

    @Test
    internal func publishedRetryHealthCannotFollowAnIdenticalRetap() throws {
      let registry = DocumentRegistry()
      let health = CredentialRetryHealth()
      let card = DocumentRegistryTests.antenna("Reader")
      let token = PublishedCardSlot(tokenID: "token", slotName: card.slotName)
      registry.replace([card])
      let emptyForm = try #require(registry.readerForm)
      let unminted = try #require(registry.reader.retries(for: card.documentID))
      registry.publish([token])
      let published = try #require(registry.reader.retries(for: card.documentID))
      let firstForm = try #require(registry.readerForm)
      #expect(firstForm != emptyForm)
      #expect(unminted !== published)
      health.select(published)
      health.markPin2RequiresChangeBeforeSigning()
      #expect(!health.pin2RequiresChangeBeforeSigning)
      health.update(nil)
      health.markChange(from: published)
      #expect(health.pin2RequiresChangeBeforeSigning)
      registry.publish([token])
      #expect(registry.reader.retries(for: card.documentID) === published)
      #expect(registry.readerForm == firstForm)
      let replacement = DocumentRegistryTests.antenna(card.slotName)
      registry.replace([replacement])
      #expect(registry.publishedIDs.isEmpty)
      registry.publish([])
      registry.publish([token])
      let fresh = try #require(registry.reader.retries(for: replacement.documentID))
      #expect(registry.readerForm != firstForm)
      health.select(fresh)
      health.markChange(from: published)
      #expect(!health.pin2RequiresChangeBeforeSigning)
      #expect(registry.reader.retries(for: card.documentID) == nil)
    }

    @Test
    internal func aReplacementCannotInheritAPendingHolderRead() {
      let original = Source.readerSlot(document: DocumentID(), generation: 1)
      let replacement = Source.readerSlot(document: DocumentID(), generation: 1)
      #expect(original.accepts(current: original, requested: [], listed: []))
      #expect(!original.accepts(current: replacement, requested: [], listed: []))
      #expect(!original.accepts(current: .inactive, requested: [], listed: []))
      #expect(!original.accepts(current: original, requested: [], listed: ["new"]))
    }

    @Test
    internal func aPublishedNameNeedsTheSameGenerationAndLiveTokenList() {
      let tokens = ["first"]
      let document = DocumentID()
      let original = Source.tokens(document: document, identifiers: tokens, generation: 1)
      let replaced = Source.tokens(document: DocumentID(), identifiers: tokens, generation: 1)
      #expect(!original.accepts(current: replaced, requested: tokens, listed: tokens))
      let retap = Source.tokens(document: document, identifiers: tokens, generation: 2)
      #expect(original.accepts(current: original, requested: tokens, listed: tokens))
      #expect(!original.accepts(current: retap, requested: tokens, listed: tokens))
      #expect(!original.accepts(current: original, requested: tokens, listed: ["other"]))
      #expect(!original.accepts(current: original, requested: tokens, listed: []))
    }
  }
#endif
