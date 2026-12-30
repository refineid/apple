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
    let unknown = WireHex.data("3B00")
    #expect(policy(insertion(Data())) == .requireManualCan)
    #expect(policy(insertion(unknown)) == .requireManualCan)
    #expect(policy(insertion(CardAnswers.idMe)) == .blockedNotTravelDocument)
    #expect(policy(insertion(CardAnswers.idMeContactless)) == .blockedNotTravelDocument)
    for state in [ReaderSlotObservation.State.empty, .missing, .muteCard, .probing] {
      #expect(policy(insertion(CardAnswers.thalesV51, state: state)) == .requireManualCan)
    }
    let passport = policy(insertion(CardAnswers.passport))
    #if os(iOS)
      #expect(passport == .requireManualCan)
    #else
      guard case .allowStoredCan = passport else {
        Issue.record("A recognized passport is eligible on macOS")
        return
      }
    #endif
    let missingCheckByte = CardAnswers.passport.dropLast()
    #expect(policy(insertion(missingCheckByte)) == .readerFailure)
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

  #if os(iOS) && REFINEID_LOCAL_CARD
    @Test
    internal func closedPassportStopsBeforeTheFirstCardCommand() async throws {
      let model = TravelDocumentModel()
      let digits = String(repeating: "1", count: CardAccessNumber.digitCount)
      let request = TravelDocumentReader.Request(
        access: try #require(CardAccessNumber(digits: digits)), storedAccess: nil,
        selection: [.portrait], expectedCertificate: nil, expectedSecurityObject: Data([1]),
        progress: { _ in Issue.record("A closed passport reported progress") })
      do {
        _ = try await model.duringBoundRead(lifetime: model.lifetime, request: request) {
          await Task.yield()
          model.clearAll()
          _ = try request.read(NoCommands(), answerToReset: CardAnswers.passport, message: nil)
          throw TravelDocumentReader.ReadError.readFailed
        }
        Issue.record("A closed passport was read")
      } catch {
        #expect(error is CancellationError)
      }
    }
  #endif

  @Test
  internal func changedHistoryStopsBeforeTheFirstCardCommand() throws {
    let registry = DocumentRegistry()
    let original = insertion(CardAnswers.thalesV51)
    registry.replace([original])
    let selected = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: original.slotName, registry: registry)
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
      CardAnswers.passport,
    ]
    for answer in changes {
      #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
        try request.read(NoCommands(), answerToReset: answer, message: nil)
      }
    }

    #expect(throws: TravelDocumentReader.ReadError.communicationInterrupted) {
      try request.read(NoCommands(), answerToReset: CardAnswers.thalesV51.dropLast(), message: nil)
    }

    // The slot and model survive, but the registry has retired this insertion.
    let replacement = insertion(CardAnswers.thalesV51)
    registry.replace([replacement])
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try request.prepareReader {
        Issue.record("Preparing a retired insertion")
        return NoCommands()
      }
    }
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try request.read(NoCommands(), answerToReset: CardAnswers.thalesV51, message: nil)
    }
    registry.replace([original])
    #expect(!permission.isCurrent)
  }

  @Test
  internal func selectionChangeCancelsPreparedAutomaticWork() async throws {
    let registry = DocumentRegistry()
    let first = insertion(CardAnswers.thalesV50)
    let next = insertion(CardAnswers.thalesV51, name: "Other")
    registry.replace([first, next])
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    model.refreshSlots(preferredSlotName: first.slotName)
    let selected = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: first.slotName, registry: registry)
    guard case .allowStoredCan(let permission) = selected else {
      Issue.record("Expected an eligible insertion")
      return
    }
    let synthetic = String(repeating: "1", count: CardAccessNumber.digitCount)
    let number = try #require(CardAccessNumber(digits: synthetic))
    let pending = model.beginRead(
      number, slot: first.slotName, read: .init(payload: .storedDetails(permission)))
    model.selectedSlotName = next.slotName
    model.selectedSlotName = first.slotName
    #expect(pending.isCancelled)
    #expect(!model.isReading)
    #expect(!model.hasAttemptedAutoRead)
    await model.readWithStoredCanIfAvailable()
    #expect(model.hasAttemptedAutoRead)
    await pending.value
  }

  @Test
  internal func readerWithoutAnAnswerRequiresVerifiedManualAccessFirst() throws {
    let registry = DocumentRegistry()
    let card = LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Reader", state: .validCard, answerToReset: nil))
    registry.replace([card])
    let owner = try #require(registry.attachment(for: card))
    func selected() -> TravelDocumentReader.AutoReadPolicy {
      TravelDocumentReader.attachedCardAutoReadPolicy(slotName: card.slotName, registry: registry)
    }
    #expect(selected() == .requireManualCan)
    owner.remember(
      try #require(
        CardAccessNumber(
          digits: String(repeating: "1", count: CardAccessNumber.digitCount))))
    guard case .allowStoredCan(let access) = selected() else {
      Issue.record("The same handle must be reusable")
      return
    }
    try access.check(answerToReset: nil)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try access.check(answerToReset: CardAnswers.passport)
    }
    registry.replace([])
    #expect(!access.isCurrent)
  }

  private func policy(_ insertion: LocalInsertion) -> TravelDocumentReader.AutoReadPolicy {
    let registry = DocumentRegistry()
    registry.replace([insertion])
    return TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: insertion.slotName, registry: registry)
  }

  private func insertion(
    _ frame: Data, name: String = "Citizen", state: ReaderSlotObservation.State = .validCard
  ) -> LocalInsertion {
    LocalInsertion(
      observation: ReaderSlotObservation(
        name: name, state: state, answerToReset: frame))
  }
}
