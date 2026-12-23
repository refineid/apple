// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Printed-serial resolution for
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
}
