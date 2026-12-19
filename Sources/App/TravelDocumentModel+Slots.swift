// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Slot discovery, tab selection, and printed-serial resolution for
/// ``TravelDocumentModel``.
extension TravelDocumentModel {
  internal static func knownPrintedSerialsBySlot() -> [String: String] {
    #if os(macOS)
      var result: [String: String] = [:]
      for card in CardSelection.shared.cards {
        if let serial = TokenInstanceID.printedSerial(fromTokenIdentifier: card.tokenID) {
          result[card.slotName] = serial
        }
      }
      let identityModel = LoginIdentityModel.shared
      for tokenID in identityModel.ownedTokenIDs {
        guard
          let slot = identityModel.slotName(ofTokenID: tokenID),
          result[slot] == nil,
          let serial = TokenInstanceID.printedSerial(fromTokenIdentifier: tokenID)
        else {
          continue
        }
        result[slot] = serial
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

  /// Applies an enumerated slot list synchronously (also used by unit tests).
  internal func applyAttachedSlots(
    _ attached: [TravelDocumentSlot],
    preferredSlotName: String?
  ) {
    let liveNames = Set(attached.map(\.slotName))
    statesBySlot = statesBySlot.filter { liveNames.contains($0.key) }
    slots = attached
    if let current = selectedSlotName, liveNames.contains(current) {
      return
    }
    if let preferred = preferredSlotName, liveNames.contains(preferred) {
      selectedSlotName = preferred
      return
    }
    selectedSlotName =
      attached.first(where: \.supportsCanTravelDocument)?.slotName
      ?? attached.first?.slotName
  }

  internal func updateTabTitleIfNeeded(for slotName: String?, document: TravelDocumentData) {
    guard
      let slotName,
      let documentNumber = document.parsedMrz?.documentNumber,
      !documentNumber.isEmpty,
      let index = slots.firstIndex(where: { $0.slotName == slotName }),
      slots[index].title != documentNumber,
      Self.knownPrintedSerialsBySlot()[slotName] == nil
    else {
      return
    }
    let existing = slots[index]
    slots[index] = TravelDocumentSlot(
      slotName: existing.slotName,
      title: documentNumber,
      isContactless: existing.isContactless,
      supportsCanTravelDocument: existing.supportsCanTravelDocument
    )
  }
}
