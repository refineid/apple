// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoTokenKit

/// Zero-I/O attached reader slot inventory for multi-card tabs in the Travel
/// Document window.
extension TravelDocumentReader {
  /// Lists all currently occupied reader slots with zero card I/O for
  /// multi-card tab presentation in the Travel Document window.
  internal static func attachedSlots(
    printedSerialBySlot: [String: String],
    documentNumberBySlot: [String: String]
  ) async -> [TravelDocumentSlot] {
    guard let manager = TKSmartCardSlotManager.default else { return [] }
    let observations = await CardSlotSearch.observations(in: manager)
    let mapped = observations.compactMap { observation in
      TravelDocumentSlot.from(
        observation: observation,
        printedSerial: printedSerialBySlot[observation.name],
        documentNumber: documentNumberBySlot[observation.name]
      )
    }
    return TravelDocumentSlot.ordered(mapped)
  }
}
