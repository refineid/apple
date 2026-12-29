// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_CONTACTLESS

  import CardCore
  import SwiftUI

  extension StatusView {
    /// One setup action per live contactless insertion.
    internal var accessPrompts: [ScopedDriverAsk] {
      guard let registry = DocumentRegistry.readersForDisplay else { return [] }
      let eligible = registry.prompts.values.filter { event in
        event.ask != .cardSlot && !model.publishedSlotNames.contains(event.slotName)
      }
      return eligible.sorted { $0.slotName < $1.slotName }
    }

    /// Whether a biometric passport rests on the antenna with no other ready
    /// identity card attached.
    internal var awaitsPassportAccess: Bool {
      availability == .cardWithoutIdentity
        && DocumentRegistry.readersForDisplay?.singlePassport != nil
    }

    /// Whether a biometric passport rests on the antenna alongside already
    /// ready identity cards.
    internal var showsInlinePassportAccess: Bool {
      availability == .ready && DocumentRegistry.readersForDisplay?.singlePassport != nil
    }

    internal var awaitingAccessNumber: Bool { !accessPrompts.isEmpty }

    /// Whether the standalone contactless CAN form owns the window (no other
    /// identity card is ready).
    internal var awaitsStandaloneAccessNumber: Bool {
      (availability != .ready && isOfferingNumber)
        || (availability == .cardWithoutIdentity && awaitingAccessNumber)
    }

    /// Whether the inline contactless CAN panel should appear beneath the
    /// ready card stack.
    internal var showsInlineContactlessAccess: Bool {
      availability == .ready && (isOfferingNumber || awaitingAccessNumber)
    }

    /// Whether the card on the antenna can be read only in the
    /// reader's card slot.
    internal var asksForCardSlot: Bool {
      guard let registry = DocumentRegistry.readersForDisplay else { return false }
      return registry.prompts.values.contains { event in
        event.ask == .cardSlot && !model.publishedSlotNames.contains(event.slotName)
      }
    }

    /// Whether the standalone card-slot prompt owns the window.
    internal var asksStandaloneForCardSlot: Bool {
      availability == .cardWithoutIdentity && asksForCardSlot
    }

    /// Whether the inline card-slot notice should appear beneath the ready
    /// card stack.
    internal var showsInlineCardSlotNotice: Bool {
      availability == .ready && !isOfferingNumber && asksForCardSlot
    }

    /// The one line for a card the antenna cannot read.
    @ViewBuilder internal var cardSlotSection: some View {
      Section {
        Text("Put the card in the reader's card slot.")
          .foregroundStyle(.secondary)
      }
    }

  }

#endif
