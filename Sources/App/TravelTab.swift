// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// One attached smart-card reader slot shown as a tab in the Travel Document
/// window.
internal struct TravelTab: Equatable, Sendable {
  internal let documentID: DocumentID

  /// Reader slot name, unique among currently attached readers.
  internal let slotName: String

  /// Short visible header for this card's tab (printed card number when
  /// known, falling back to MRZ document number, Passport, NFC, or slot name).
  internal let title: String

  /// Whether this slot's ATR indicates a contactless interface.
  internal let isContactless: Bool

  /// Whether this slot's ATR is positively recognized as CAN-PACE capable.
  internal let supportsCanTravelDocument: Bool

  /// An unrecognized document can still be opened manually on the Mac.
  ///
  /// A known organization card must never offer a CAN prompt.
  internal static func accepts(_ observation: ReaderSlotObservation) -> Bool {
    guard observation.state == .validCard else { return false }
    guard let atr = observation.answerToReset else { return true }
    switch FineidCardModel.travelAccess(answerToReset: atr) {
    case .blocked, .invalidFrame:
      return false
    case .manual, .recognized:
      return true
    }
  }

  /// Builds a tab for a slot that accepts a travel read.
  internal static func from(
    insertion: LocalInsertion,
    printedSerial: String?,
    documentNumber: String?
  ) -> Self? {
    let observation = insertion.observation
    guard Self.accepts(observation) else { return nil }
    let contactless = observation.interface == .contactless
    let kind = DocumentKind(model: observation.cardModel)
    let tabTitle = Self.resolvedTitle(
      printedSerial: printedSerial,
      documentNumber: documentNumber,
      isPassport: kind == .finnishPassport,
      isContactless: contactless,
      slotName: observation.name
    )
    return Self(
      documentID: insertion.documentID, slotName: observation.name,
      title: tabTitle,
      isContactless: contactless,
      supportsCanTravelDocument: kind.capabilities.supportsCanTravelDocument
    )
  }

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
