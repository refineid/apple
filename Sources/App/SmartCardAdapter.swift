// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit

/// Captures observations from a local CryptoTokenKit slot manager.
internal struct SmartCardAdapter {
  /// A new session must belong to the same insertion as the original handle.
  internal struct SmartCardAdapterSlot<Handle> {
    internal let insertion: LocalInsertion
    internal let anchor: Handle

    internal func acquire(
      _ requested: LocalInsertion, open: (Handle) -> Handle?, valid: (Handle) -> Bool
    ) -> Handle? {
      guard insertion == requested, let session = open(anchor),
        valid(anchor), valid(session)
      else { return nil }
      return session
    }
  }

  private var slots: [String: SmartCardAdapterSlot<TKSmartCard>] = [:]
  private var suspended: [String: SmartCardAdapterSlot<TKSmartCard>] = [:]

  /// Captures the reported state and ATR of each attached slot.
  internal static func observations(manager: TKSmartCardSlotManager) async
    -> [ReaderSlotObservation]
  {
    var observations: [ReaderSlotObservation] = []
    for name in manager.slotNames {
      if let slot = await manager.getSlot(withName: name) {
        observations.append(ReaderSlotObservation(name: name, slot: slot))
      }
    }
    return observations
  }

  /// Classifies attached slots and distinguishes mute cards from responsive cards.
  internal static func diagnose(manager: TKSmartCardSlotManager) async -> ReaderSlotDiagnosis {
    await ReaderSlotDiagnosis.diagnose(observations(manager: manager))
  }

  /// A removed TKSmartCard stays invalid after reinsertion, even with an identical ATR.
  internal mutating func observe(
    _ observations: [ReaderSlotObservation], slots live: [String: TKSmartCardSlot]
  ) -> [LocalInsertion] {
    var next: [String: SmartCardAdapterSlot<TKSmartCard>] = [:]
    var inactive: [String: SmartCardAdapterSlot<TKSmartCard>] = [:]
    for observation in observations {
      let name = observation.name
      guard CardTransport.transport(forSlotNamed: name) == .reader, let slot = live[name] else {
        continue
      }
      // A protocol reset can briefly report empty. Withdraw the source
      // immediately and keep only a still-valid anchor for revalidation.
      let previous = slots[name] ?? suspended[name]
      if observation.state == .empty || observation.state == .probing,
        let current = previous, current.anchor.slot === slot, current.anchor.isValid
      {
        if observation.state == .probing, slots[name] != nil {
          next[name] = current
        } else {
          inactive[name] = current
        }
        continue
      }
      guard observation.state == .validCard, slot.state == .validCard else { continue }
      if let current = previous, current.anchor.slot === slot,
        current.anchor.isValid, current.insertion.observation == observation
      {
        next[name] = current
      } else if let card = slot.makeSmartCard(), card.isValid {
        let insertion = LocalInsertion(observation: observation)
        next[name] = SmartCardAdapterSlot(insertion: insertion, anchor: card)
      }
    }
    suspended = inactive
    slots = next
    return next.values.map(\.insertion)
  }

  internal func isCurrent(_ insertion: LocalInsertion) -> Bool {
    guard let current = slots[insertion.slotName], current.insertion == insertion else {
      return false
    }
    return current.anchor.isValid
  }

  /// Acquire the session object first, then check the original handle to close the swap race.
  internal func candidate(_ insertion: LocalInsertion) -> CardMaintenance.UncheckedCard? {
    guard let slot = slots[insertion.slotName],
      let card = slot.acquire(
        insertion,
        open: { handle in
          handle.slot.state == .validCard ? handle.slot.makeSmartCard() : nil
        }, valid: { $0.isValid })
    else { return nil }
    return CardMaintenance.UncheckedCard(card)
  }
}
