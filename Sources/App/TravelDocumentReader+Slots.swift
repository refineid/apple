// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation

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
    let occupied = await CardSlotSearch.allOccupied(in: manager)
    let mapped = occupied.map { entry -> TravelDocumentSlot in
      let atrBytes = entry.slot.atr?.bytes
      let isContactless =
        atrBytes.map { AnswerToReset.indicatesContactlessInterface(bytes: $0) } ?? false
      let parsedAtr = atrBytes.flatMap(AnswerToReset.init(bytes:))
      let model = parsedAtr.flatMap(FineidCardModel.classify(answerToReset:))
      let isPassport = model == .finnishPassport
      let supportsCan = model?.supportsCanTravelDocument ?? false
      let title = TravelDocumentSlot.resolvedTitle(
        printedSerial: printedSerialBySlot[entry.name],
        documentNumber: documentNumberBySlot[entry.name],
        isPassport: isPassport,
        isContactless: isContactless,
        slotName: entry.name
      )
      return TravelDocumentSlot(
        slotName: entry.name,
        title: title,
        isContactless: isContactless,
        supportsCanTravelDocument: supportsCan
      )
    }
    return TravelDocumentSlot.ordered(mapped)
  }
}
