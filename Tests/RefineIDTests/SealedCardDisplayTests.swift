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
    internal func retapInstructionsFollowOnlyTheSubmittingAntenna() {
      let pad = "Antenna"
      let contact = "Contact"
      let prompt = ScopedDriverAsk(slotName: pad, ask: .cardAccessNumber)
      var submission = SealedCardSection.Submission(prompt: prompt, occupied: [pad, contact])
      submission.update(occupied: [pad], lift: .init(slotName: contact, observed: .now))
      #expect(submission.step == .liftCard)
      submission.update(occupied: [contact], lift: nil)
      #expect(submission.step == .layCard)
      submission.update(occupied: [], lift: nil)
      #expect(submission.step == .layCard)
      submission.update(occupied: [pad], lift: nil)
      #expect(submission.step == .verdict)
      submission.update(occupied: [], lift: nil)
      #expect(submission.step == .verdict)
    }

    @Test
    internal func retapBeforeRecountDoesNotRepeatTheLiftInstruction() {
      let prompt = ScopedDriverAsk(slotName: "Pad", ask: .cardAccessNumber)
      let previous = CardPresence.ReaderLift(slotName: "Pad", observed: .now)
      var submission = SealedCardSection.Submission(prompt: prompt, occupied: ["Pad"])
      submission.update(occupied: ["Pad"], lift: previous)
      #expect(submission.step == .liftCard)
      let next = ContinuousClock.now.advanced(by: .seconds(1))
      submission.update(occupied: ["Pad"], lift: .init(slotName: "Pad", observed: next))
      #expect(submission.step == .verdict)
    }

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
