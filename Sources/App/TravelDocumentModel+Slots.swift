// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Slot discovery and printed-serial resolution for
/// ``TravelDocumentModel``.
extension TravelDocumentModel {
  internal static func knownPrintedSerialsBySlot() -> [String: String] {
    #if os(macOS)
      var result: [String: String] = [:]
      for card in CardSelection.shared.cards {
        if let serial = card.printedSerial {
          result[card.slotName] = serial
        }
      }
      for publication in LoginIdentityModel.shared.publishedCardSlots {
        guard result[publication.slotName] == nil, let serial = publication.printedSerial else {
          continue
        }
        result[publication.slotName] = serial
      }
      return result
    #else
      return [:]
    #endif
  }

  /// Refreshes the list of attached card slots, pruning volatile state for
  /// departed slots and preserving already-read documents for remaining ones.
  internal func refreshSlots(preferredSlotName: String?) async {
    let serialBySlot = Self.knownPrintedSerialsBySlot()
    let documentNumberBySlot = statesBySlot.compactMapValues { entry in
      entry.document?.parsedMrz?.documentNumber
    }
    let attached = await TravelDocumentReader.attachedSlots(
      printedSerialBySlot: serialBySlot,
      documentNumberBySlot: documentNumberBySlot
    )
    applyAttachedSlots(attached, preferredSlotName: preferredSlotName)
  }
}
