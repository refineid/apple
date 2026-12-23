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
      result.merge(LoginIdentityModel.shared.printedSerialsBySlot) { selected, _ in selected }
      return result
    #else
      return [:]
    #endif
  }
}
