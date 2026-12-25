// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit

/// Owns live handles for the local catalog.
@MainActor
internal final class LocalDocumentReader {
  private var adapter = SmartCardAdapter()

  internal func observe(
    _ observations: [ReaderSlotObservation], slots: [String: TKSmartCardSlot]
  ) -> [LocalInsertion] {
    adapter.observe(observations, slots: slots)
  }

  internal func isCurrent(_ insertion: LocalInsertion) -> Bool {
    adapter.isCurrent(insertion)
  }

  internal func candidate(_ insertion: LocalInsertion) -> CardMaintenance.UncheckedCard? {
    adapter.candidate(insertion)
  }
}
