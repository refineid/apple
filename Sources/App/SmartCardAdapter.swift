// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit

/// Captures observations from a local CryptoTokenKit slot manager.
internal struct SmartCardAdapter {
  private let manager: TKSmartCardSlotManager

  internal init(manager: TKSmartCardSlotManager) {
    self.manager = manager
  }

  /// Captures the reported state and ATR of each attached slot.
  internal func observations() async -> [ReaderSlotObservation] {
    var observations: [ReaderSlotObservation] = []
    for name in manager.slotNames {
      if let slot = await manager.getSlot(withName: name) {
        observations.append(ReaderSlotObservation(name: name, slot: slot))
      }
    }
    return observations
  }

  /// Classifies attached slots and distinguishes mute cards from responsive cards.
  internal func diagnose() async -> ReaderSlotDiagnosis {
    await ReaderSlotDiagnosis.diagnose(observations())
  }
}
