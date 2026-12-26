// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentSlotsTests {
  private static let passportATR = Data([
    0x3B, 0x8C, 0x80, 0x01, 0x80, 0x31, 0xD8, 0x65, 0xB0, 0x85, 0x05, 0x00,
    0x11, 0x82, 0x90, 0x00, 0x32,
  ])

  @Test("tab header prefers printed card number, then document number, then Passport/NFC/slot")
  internal func resolvedTitlePriority() {
    #expect(
      TravelTab.resolvedTitle(
        printedSerial: "123456789",
        documentNumber: "CP000001",
        isPassport: true,
        isContactless: true,
        slotName: "Reader 1") == "123456789")
    #expect(
      TravelTab.resolvedTitle(
        printedSerial: nil,
        documentNumber: "CP000001",
        isPassport: true,
        isContactless: true,
        slotName: "Reader 1") == "CP000001")
    #expect(
      TravelTab.resolvedTitle(
        printedSerial: nil,
        documentNumber: nil,
        isPassport: true,
        isContactless: true,
        slotName: "Reader 1") == String(localized: "Passport"))
    #expect(
      TravelTab.resolvedTitle(
        printedSerial: nil,
        documentNumber: nil,
        isPassport: false,
        isContactless: true,
        slotName: "Reader 1") == "NFC")
    #expect(
      TravelTab.resolvedTitle(
        printedSerial: nil,
        documentNumber: nil,
        isPassport: false,
        isContactless: false,
        slotName: "Reader 1") == "Reader 1")
  }

  @Test("passport tab comes from a responsive reader observation")
  internal func projectsPassportSlot() throws {
    let observed = ReaderSlotObservation(
      name: "Reader", state: .validCard, answerToReset: Self.passportATR)
    let tab = try #require(
      TravelTab.from(
        insertion: LocalInsertion(observation: observed), printedSerial: nil, documentNumber: nil))
    #expect(tab.slotName == observed.name)
    #expect(tab.title == String(localized: "Passport"))
    #expect(tab.isContactless)
    #expect(tab.supportsCanTravelDocument)

    let probing = ReaderSlotObservation(
      name: observed.name, state: .probing, answerToReset: Self.passportATR)
    #expect(
      TravelTab.from(
        insertion: LocalInsertion(observation: probing), printedSerial: nil, documentNumber: nil)
        == nil)
  }

  @Test("reader travel actions follow only live, capable local documents")
  internal func readerTravelAvailability() {
    let registry = DocumentRegistry()
    #expect(!registry.hasReaderTravelDocument)
    let passport = LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Reader", state: .validCard, answerToReset: Self.passportATR))
    registry.replace([passport])
    #expect(registry.hasReaderTravelDocument)
    let unknown = LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Reader", state: .validCard, answerToReset: Data([0x3B, 0x00])))
    registry.replace([unknown])
    #expect(!registry.hasReaderTravelDocument)
    registry.replace([passport, unknown])
    #expect(!registry.hasReaderTravelDocument)
    registry.replace([passport])
    registry.replace([])
    #expect(!registry.hasReaderTravelDocument)
  }

  @Test("automatic travel reads require an eligible ATR")
  internal func automaticReadPolicy() {
    typealias Policy = TravelDocumentReader.AutoReadPolicy
    let organizationATR = Data([
      0x3B, 0xDD, 0x96, 0x00, 0x80, 0x31, 0xFE, 0x45, 0x00, 0x31, 0xB8, 0x64,
      0x04, 0x29, 0xEC, 0xC1, 0x73, 0x94, 0x01, 0x80, 0x82, 0x48,
    ])
    let unknownATR = Data([0x3B, 0x00])
    #expect(Policy.evaluate(answerToResets: []) == .requireManualCan)
    #expect(Policy.evaluate(answerToResets: [unknownATR]) == .requireManualCan)
    #expect(
      Policy.evaluate(answerToResets: [organizationATR, unknownATR]) == .blockedNotTravelDocument)
    #expect(Policy.evaluate(answerToResets: [Self.passportATR]) == .allowStoredCan)
    #expect(
      Policy.evaluate(answerToResets: [organizationATR, Self.passportATR]) == .allowStoredCan)
  }

  @Test("active slot falls back to an attached tab when the selected name is stale")
  internal func activeSlotFallback() {
    let model = TravelDocumentModel()
    let slot = TravelTab(
      documentID: DocumentID(), slotName: "Reader",
      title: "Reader",
      isContactless: false,
      supportsCanTravelDocument: true)
    let otherSlot = TravelTab(
      documentID: DocumentID(), slotName: "Other Reader",
      title: "Other Reader",
      isContactless: true,
      supportsCanTravelDocument: true)
    #expect(model.activeSlotName == nil)
    model.applyAttachedSlots([slot, otherSlot], preferredSlotName: otherSlot.slotName)
    #expect(model.activeSlotName == otherSlot.slotName)
    model.selectedSlotName = "Departed Reader"
    #expect(model.activeSlotName == slot.slotName)
    model.clearAll()
    #expect(model.activeSlotName == nil)
  }

  @Test("model tracks independent per-slot state and prunes departed cards")
  internal func perSlotStateAndPruning() {
    let model = TravelDocumentModel()
    let orgSlot = TravelTab(
      documentID: DocumentID(), slotName: "Generic Reader",
      title: "600000001",
      isContactless: false,
      supportsCanTravelDocument: false)
    let citizenSlot = TravelTab(
      documentID: DocumentID(), slotName: "Dual Reader(2)",
      title: "500000002",
      isContactless: false,
      supportsCanTravelDocument: true)
    let passportSlot = TravelTab(
      documentID: DocumentID(), slotName: "Dual Reader(1)",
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
    model.applyAttachedSlots([orgSlot, passportSlot, citizenSlot], preferredSlotName: nil)
    model.selectedSlotName = citizenSlot.slotName
    #expect(model.cardAccessNumber.isEmpty)

    model.clearAll()
    #expect(model.slots.isEmpty)
    #expect(model.selectedSlotName == nil)
    model.applyAttachedSlots([passportSlot], preferredSlotName: nil)
    #expect(model.cardAccessNumber.isEmpty)
  }

  @Test("preferred slot from main window choice is selected when present")
  internal func preferredSlotSelection() {
    let model = TravelDocumentModel()
    let first = TravelTab(
      documentID: DocumentID(), slotName: "Reader A",
      title: "111111111",
      isContactless: false,
      supportsCanTravelDocument: true)
    let second = TravelTab(
      documentID: DocumentID(), slotName: "Reader B",
      title: "222222222",
      isContactless: false,
      supportsCanTravelDocument: true)

    model.applyAttachedSlots([first, second], preferredSlotName: second.slotName)
    #expect(model.selectedSlotName == second.slotName)
  }
}
