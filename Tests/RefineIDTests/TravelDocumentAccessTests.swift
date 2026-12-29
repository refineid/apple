// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentAccessTests {
  private struct NoCommands: CardChannel {
    var readChunkLength: ReadChunkLength { .plain }

    func transmit(_: Data) throws -> Data {
      Issue.record("A stale read sent a card command")
      throw CancellationError()
    }
  }

  @Test("An access field expires on tab change, replacement or closing the view")
  internal func fieldBelongsToOneSelection() throws {
    let model = TravelDocumentModel()
    func tab(_ name: String) -> TravelTab {
      TravelTab(
        documentID: DocumentID(), slotName: name, title: name,
        isContactless: false, supportsCanTravelDocument: true)
    }
    let first = tab("First")
    let second = tab("Second")
    let live = [first.slotName: first.documentID, second.slotName: second.documentID]
    model.applyAttachedSlots([first, second], preferredSlotName: first.slotName)
    let original = try #require(model.accessTarget(in: live, nearField: false))
    model.selectedSlotName = second.slotName
    #expect(model.accessTarget(in: live, nearField: false) != original)
    let replacement = tab(first.slotName)
    model.applyAttachedSlots([replacement], preferredSlotName: first.slotName)
    let insertion = [replacement.slotName: replacement.documentID]
    #expect(model.accessTarget(in: insertion, nearField: false) != original)
    model.clearAll()
    let phone = try #require(model.accessTarget(in: [:], nearField: true))
    model.clearAll()
    #expect(model.accessTarget(in: [:], nearField: true) != phone)
  }

  @Test("CAN entry requires this exact local insertion or an available local NFC antenna")
  internal func onlyLocalInsertionOwnsAccessEntry() {
    let model = TravelDocumentModel()
    let tab = TravelTab(
      documentID: DocumentID(), slotName: "Reader", title: "Reader",
      isContactless: false, supportsCanTravelDocument: true)
    let local = [tab.slotName: tab.documentID]
    #expect(!model.hasLocalTarget(in: [:], nearField: false))
    #expect(!model.hasLocalTarget(in: local, nearField: false))
    #expect(model.hasLocalTarget(in: [:], nearField: true))
    #expect(!model.hasLocalTarget(in: local, nearField: true))
    model.applyAttachedSlots([tab], preferredSlotName: nil)
    #expect(model.hasLocalTarget(in: local, nearField: false))
    #expect(model.hasLocalTarget(in: local, nearField: true))
    #expect(!model.hasLocalTarget(in: [:], nearField: true))
    #expect(!model.hasLocalTarget(in: [tab.slotName: DocumentID()], nearField: true))
    #expect(!model.hasLocalTarget(in: [:], nearField: false))
    #expect(!model.hasLocalTarget(in: [tab.slotName: DocumentID()], nearField: false))
    #expect(!model.hasLocalTarget(in: ["Other": tab.documentID], nearField: false))
    model.clearAll()
    #expect(!model.hasLocalTarget(in: [:], nearField: false))
    #expect(!model.hasLocalTarget(in: local, nearField: false))
  }

  @Test("An organization card cannot open a travel tab, even for a manual read")
  internal func readerTravelSelection() {
    let organizationATR = CardAnswers.idMe
    let unknownATR = WireHex.data("3B00")
    let organization = ReaderSlotObservation(
      name: "Contact", state: .validCard, answerToReset: organizationATR)
    let unknown = ReaderSlotObservation(
      name: "Pad", state: .validCard, answerToReset: unknownATR)
    #expect(!TravelTab.accepts(organization))
    let inserted = LocalInsertion(observation: organization)
    #expect(
      TravelTab.from(insertion: inserted, printedSerial: nil, documentNumber: nil) == nil)
    #expect(TravelTab.accepts(unknown))
  }

  @Test("automatic travel reads require an eligible live insertion")
  internal func automaticReadPolicy() {
    typealias Policy = TravelDocumentReader.AutoReadPolicy
    let unknown = WireHex.data("3B00")
    #expect(Policy.evaluate(insertion(Data())) == .requireManualCan)
    #expect(Policy.evaluate(insertion(unknown)) == .requireManualCan)
    #expect(Policy.evaluate(insertion(CardAnswers.idMe)) == .blockedNotTravelDocument)
    #expect(Policy.evaluate(insertion(CardAnswers.idMeContactless)) == .blockedNotTravelDocument)
    for state in [ReaderSlotObservation.State.empty, .missing, .muteCard, .probing] {
      #expect(Policy.evaluate(insertion(CardAnswers.thalesV51, state: state)) == .requireManualCan)
    }
    let passport = Policy.evaluate(insertion(CardAnswers.passport))
    #if os(iOS)
      #expect(passport == .requireManualCan)
    #else
      guard case .allowStoredCan = passport else {
        Issue.record("A recognized passport is eligible on macOS")
        return
      }
    #endif
    let missingCheckByte = CardAnswers.passport.dropLast()
    #expect(Policy.evaluate(insertion(missingCheckByte)) == .blockedNotTravelDocument)
  }

  @Test
  internal func eligibilityStaysWithTheSelectedReader() {
    let registry = DocumentRegistry()
    let blocked = insertion(CardAnswers.idMe, name: "Organization")
    let citizen = insertion(CardAnswers.thalesV51)
    registry.replace([blocked, citizen])
    #expect(
      TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: blocked.slotName, registry: registry) == .blockedNotTravelDocument)
    let selected = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: citizen.slotName, registry: registry)
    guard case .allowStoredCan(let permission) = selected else {
      Issue.record("Eligible reader was refused")
      return
    }
    #expect(permission.matches(.readerSlot(citizen.slotName, citizen.documentID)))
    #expect(!permission.matches(.nearField))
    #expect(!permission.matches(.readerSlot(blocked.slotName, citizen.documentID)))
    let replacement = insertion(CardAnswers.thalesV51)
    #expect(!permission.matches(.readerSlot(replacement.slotName, replacement.documentID)))
    #expect(!permission.matches(.readerSlot(blocked.slotName, blocked.documentID)))
  }

  @Test
  internal func changedHistoryStopsBeforeTheFirstCardCommand() throws {
    let selected = TravelDocumentReader.AutoReadPolicy.evaluate(insertion(CardAnswers.thalesV51))
    guard case .allowStoredCan(let permission) = selected else {
      Issue.record("Eligible reader was refused")
      return
    }
    let synthetic = String(repeating: "1", count: CardAccessNumber.digitCount)
    let number = try #require(CardAccessNumber(digits: synthetic))
    let request = TravelDocumentReader.Request(
      access: number, storedAccess: permission, selection: [],
      expectedCertificate: nil, expectedSecurityObject: nil,
      progress: { _ in Issue.record("A stale read reported progress") })
    try request.checkAccess(answerToReset: CardAnswers.thalesV51)
    try request.checkAccess(answerToReset: CardAnswers.thalesV51Contactless)
    let unknown = WireHex.data("3B00")
    let changes: [Data?] = [
      nil, Data(), unknown, CardAnswers.idMe, CardAnswers.thalesV50,
      CardAnswers.passport, CardAnswers.thalesV51.dropLast(),
    ]
    for answer in changes {
      #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
        try request.read(NoCommands(), answerToReset: answer, message: nil)
      }
    }
  }

  private func insertion(
    _ frame: Data, name: String = "Citizen", state: ReaderSlotObservation.State = .validCard
  ) -> LocalInsertion {
    LocalInsertion(
      observation: ReaderSlotObservation(
        name: name, state: state, answerToReset: frame))
  }
}
