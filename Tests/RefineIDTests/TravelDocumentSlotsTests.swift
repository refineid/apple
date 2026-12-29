// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentSlotsTests {
  /// Finnish passport PC/SC observation on 2026-12-19.
  internal static let passportATR = WireHex.data("3B8C80018031D865B08505001182900032")

  @Test
  internal func localReadsRequestOneImageAfterDetails() {
    let identity = Data("synthetic signed inventory".utf8)
    let details = TravelDocumentReader.Payload.details
    #expect(details.selection.isEmpty && details.expectedSecurityObject == nil)
    let portrait = TravelDocumentReader.Payload.image(.portrait, securityObject: identity)
    let signature = TravelDocumentReader.Payload.image(.signature, securityObject: identity)
    #expect(portrait.selection == .portrait && portrait.expectedSecurityObject == identity)
    #expect(signature.selection == .signature && signature.expectedSecurityObject == identity)
  }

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
        name: "Reader", state: .validCard, answerToReset: WireHex.data("3B00")))
    registry.replace([unknown])
    #expect(!registry.hasReaderTravelDocument)
    registry.replace([passport, unknown])
    #expect(!registry.hasReaderTravelDocument)
    registry.replace([passport])
    registry.replace([])
    #expect(!registry.hasReaderTravelDocument)
  }

  #if os(iOS)
    @Test("only a complete numeric edit submits a reader CAN")
    internal func readerAccessEntry() {
      let length = CardAccessNumber.digitCount
      let complete = String(repeating: "0", count: length)
      func submits(_ text: String) -> Bool {
        CodeBoxesField.edit(
          from: "", to: text, length: length, filter: ReaderTravelView.acceptedDigits
        ).completes
      }
      #expect(submits(complete))
      #expect(!submits(String(complete.dropLast())))
      #expect(!submits(complete + "0"))
      #expect(!submits("A" + complete))
    }

    @Test("a lone passport opens travel data and a retap gets a new prompt")
    internal func passportPresentation() throws {
      let registry = DocumentRegistry()
      func route() -> ReaderTravelRoute {
        ReaderTravelRoute(registry: registry, offersNearField: false)
      }
      #expect(route() == .unavailable)
      let observed = ReaderSlotObservation(
        name: "Pad", state: .validCard, answerToReset: Self.passportATR)
      let first = LocalInsertion(observation: observed)
      registry.replace([first])
      let tab = try #require(
        TravelTab.from(insertion: first, printedSerial: nil, documentNumber: nil))
      #expect(route() == .passport(tab))
      #expect(
        TravelDocumentReader.attachedCardAutoReadPolicy(
          slotName: first.slotName, registry: registry) == .requireManualCan)
      #expect(ReaderTravelRoute(registry: registry, offersNearField: true) == .unavailable)
      registry.replace([])
      #expect(route() == .unavailable)
      let replacement = LocalInsertion(observation: observed)
      registry.replace([replacement])
      let next = try #require(
        TravelTab.from(insertion: replacement, printedSerial: nil, documentNumber: nil))
      #expect(route() == .passport(next))
      #expect(tab.documentID != next.documentID)
    }

    @Test("a travel-capable identity card keeps its menu, including alongside a passport")
    internal func identityCardPresentation() {
      let registry = DocumentRegistry()
      // DVV Technology note - ATR/ATS bytes v1.0, Thales MultiApp v5.0.
      let citizenATR = WireHex.data("3B7F9600008031B865B085050011122460829000")
      let citizen = LocalInsertion(
        observation: ReaderSlotObservation(
          name: "Contact", state: .validCard,
          answerToReset: citizenATR))
      let passport = LocalInsertion(
        observation: ReaderSlotObservation(
          name: "Pad", state: .validCard, answerToReset: Self.passportATR))
      registry.replace([citizen])
      func options() -> [DocumentID] {
        ReaderTravelRoute(registry: registry, offersNearField: false).menuDocuments.map(
          \.documentID)
      }
      #expect(options() == [citizen.documentID])
      registry.replace([citizen, passport])
      #expect(Set(options()) == [citizen.documentID, passport.documentID])
      registry.replace([DocumentRegistryTests.antenna("Pad")])
      #expect(ReaderTravelRoute(registry: registry, offersNearField: false) == .unavailable)
    }
  #endif

  @Test("automatic travel reads require an eligible ATR")
  internal func automaticReadPolicy() {
    typealias Policy = TravelDocumentReader.AutoReadPolicy
    // DVV Technology note - ATR/ATS bytes v1.0, Idemia ID.me.
    let organizationATR = WireHex.data("3BDD96008031FE450031B8640429ECC1739401808248")
    let unknownATR = WireHex.data("3B00")
    #expect(Policy.evaluate(answerToResets: []) == .requireManualCan)
    #expect(Policy.evaluate(answerToResets: [unknownATR]) == .requireManualCan)
    #expect(
      Policy.evaluate(answerToResets: [organizationATR, unknownATR]) == .blockedNotTravelDocument)
    #expect(Policy.evaluate(answerToResets: [Self.passportATR]) == .allowStoredCan)
    let missingCheckByte = Self.passportATR.dropLast()
    #expect(Policy.evaluate(answerToResets: [missingCheckByte]) == .blockedNotTravelDocument)
    #expect(Policy.evaluate(answerToResets: [Data()]) == .requireManualCan)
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
