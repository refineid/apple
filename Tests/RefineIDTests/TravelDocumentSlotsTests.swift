// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentSlotsTests {
  @Test("tab header prefers printed card number, then document number, then Passport/NFC/slot")
  internal func resolvedTitlePriority() {
    #expect(
      TravelDocumentSlot.resolvedTitle(
        printedSerial: "123456789",
        documentNumber: "CP000001",
        isPassport: true,
        isContactless: true,
        slotName: "Reader 1") == "123456789")
    #expect(
      TravelDocumentSlot.resolvedTitle(
        printedSerial: nil,
        documentNumber: "CP000001",
        isPassport: true,
        isContactless: true,
        slotName: "Reader 1") == "CP000001")
    #expect(
      TravelDocumentSlot.resolvedTitle(
        printedSerial: nil,
        documentNumber: nil,
        isPassport: true,
        isContactless: true,
        slotName: "Reader 1") == String(localized: "Passport"))
    #expect(
      TravelDocumentSlot.resolvedTitle(
        printedSerial: nil,
        documentNumber: nil,
        isPassport: false,
        isContactless: true,
        slotName: "Reader 1") == "NFC")
    #expect(
      TravelDocumentSlot.resolvedTitle(
        printedSerial: nil,
        documentNumber: nil,
        isPassport: false,
        isContactless: false,
        slotName: "Reader 1") == "Reader 1")
  }

  @Test("model tracks independent per-slot state and prunes departed cards")
  internal func perSlotStateAndPruning() {
    let model = TravelDocumentModel()
    let orgSlot = TravelDocumentSlot(
      slotName: "Generic Reader",
      title: "600000001",
      isContactless: false,
      supportsCanTravelDocument: false)
    let citizenSlot = TravelDocumentSlot(
      slotName: "Dual Reader(2)",
      title: "500000002",
      isContactless: false,
      supportsCanTravelDocument: true)
    let passportSlot = TravelDocumentSlot(
      slotName: "Dual Reader(1)",
      title: "CP123456",
      isContactless: true,
      supportsCanTravelDocument: true)

    model.applyAttachedSlots([orgSlot, citizenSlot, passportSlot], preferredSlotName: nil)
    #expect(model.slots.count == 3)
    #expect(model.selectedSlotName == citizenSlot.slotName)

    model.cardAccessNumber = "111111"
    model.selectedSlotName = passportSlot.slotName
    #expect(model.cardAccessNumber.isEmpty)
    model.cardAccessNumber = "222222"

    model.selectedSlotName = citizenSlot.slotName
    #expect(model.cardAccessNumber == "111111")

    // Removing the citizen card wipes its volatile state and moves selection to a remaining card.
    model.applyAttachedSlots([orgSlot, passportSlot], preferredSlotName: nil)
    #expect(model.slots.count == 2)
    #expect(model.selectedSlotName == passportSlot.slotName)
    #expect(model.cardAccessNumber == "222222")
    #expect(model.statesBySlot[citizenSlot.slotName] == nil)

    model.clearAll()
    #expect(model.slots.isEmpty)
    #expect(model.selectedSlotName == nil)
    #expect(model.statesBySlot.isEmpty)
  }

  @Test("preferred slot from main window choice is selected when present")
  internal func preferredSlotSelection() {
    let model = TravelDocumentModel()
    let first = TravelDocumentSlot(
      slotName: "Reader A",
      title: "111111111",
      isContactless: false,
      supportsCanTravelDocument: true)
    let second = TravelDocumentSlot(
      slotName: "Reader B",
      title: "222222222",
      isContactless: false,
      supportsCanTravelDocument: true)

    model.applyAttachedSlots([first, second], preferredSlotName: second.slotName)
    #expect(model.selectedSlotName == second.slotName)
  }
}
