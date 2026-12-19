// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One attached smart-card reader slot shown as a tab in the Travel Document
/// window.
internal struct TravelDocumentSlot: Equatable, Sendable {
  /// Reader slot name, unique among currently attached readers.
  internal let slotName: String

  /// Short visible header for this card's tab (printed card number when
  /// known, falling back to MRZ document number, Passport, NFC, or slot name).
  internal let title: String

  /// Whether this slot's ATR indicates a contactless interface.
  internal let isContactless: Bool

  /// Whether this slot's ATR is positively recognized as CAN-PACE capable.
  internal let supportsCanTravelDocument: Bool

  /// Chooses the clearest visible identification label for one card tab.
  internal static func resolvedTitle(
    printedSerial: String?,
    documentNumber: String?,
    isPassport: Bool,
    isContactless: Bool,
    slotName: String
  ) -> String {
    if let printedSerial, !printedSerial.isEmpty {
      return printedSerial
    }
    if let documentNumber, !documentNumber.isEmpty {
      return documentNumber
    }
    if isPassport {
      return String(localized: "Passport")
    }
    if isContactless {
      return "NFC"
    }
    return slotName
  }

  /// Orders card tabs deterministically so tab positions do not jump when
  /// PC/SC enumerates readers in a different order.
  internal static func ordered(_ slots: [Self]) -> [Self] {
    slots.sorted { lhs, rhs in
      let byTitle = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
      if byTitle != .orderedSame {
        return byTitle == .orderedAscending
      }
      return lhs.slotName < rhs.slotName
    }
  }
}
