// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_CONTACTLESS

  import CardCore
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  @Suite
  @MainActor
  internal struct SealedCardDisplayTests {
    @Test
    internal func onlyTheSubmittingReaderCanEndTheRetap() {
      let registry = DocumentRegistry()
      let pair = ["First", "Second"].map { name in
        LocalInsertion(
          observation: ReaderSlotObservation(
            name: name, state: .validCard, answerToReset: Data([0x3B, 0x80, 0x80, 0x01, 0x01])))
      }
      let first = ScopedDriverAsk(slotName: "First", ask: .cardAccessNumber)
      let second = ScopedDriverAsk(slotName: "Second", ask: .cardAccessNumber)
      registry.replace(pair)
      registry.receive([first, second])
      #expect(registry.accepts(first))
      #expect(registry.accepts(second))
      registry.publish([PublishedCardSlot(tokenID: "another", slotName: "Second")])
      #expect(!registry.answered(first))
      #expect(registry.answered(second))
      registry.replace([pair[1]])
      #expect(!registry.accepts(first))
      #expect(!registry.answered(first))
      registry.replace(pair)
      registry.receive([ScopedDriverAsk(slotName: "First", ask: .refusedAccessNumber)])
      #expect(registry.answered(first))
      #expect(!registry.accepts(first))
    }
  }

#endif
