// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct ReaderHolderTests {
    private typealias Source = ReaderIdentityModeModel.HolderReadKey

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
      let original = Source.tokens(identifiers: tokens, generation: 1)
      let retap = Source.tokens(identifiers: tokens, generation: 2)
      #expect(original.accepts(current: original, requested: tokens, listed: tokens))
      #expect(!original.accepts(current: retap, requested: tokens, listed: tokens))
      #expect(!original.accepts(current: original, requested: tokens, listed: ["other"]))
      #expect(!original.accepts(current: original, requested: tokens, listed: []))
    }
  }
#endif
