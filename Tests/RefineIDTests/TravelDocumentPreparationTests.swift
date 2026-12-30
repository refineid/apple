// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentPreparationTests {
  private func insertion(_ frame: Data, name: String = "Reader") -> LocalInsertion {
    LocalInsertion(
      observation: ReaderSlotObservation(name: name, state: .validCard, answerToReset: frame))
  }

  private func syntheticNumber() throws -> CardAccessNumber {
    let digits = String(repeating: "1", count: CardAccessNumber.digitCount)
    return try #require(CardAccessNumber(digits: digits))
  }

  @Test
  internal func aReaderInterruptionRevokesTheOriginalAntenna() throws {
    let registry = DocumentRegistry()
    registry.replace([])
    let antenna = try #require(DocumentRegistry.Antenna(in: registry))
    let request = TravelDocumentReader.Request(
      access: try syntheticNumber(), storedAccess: nil, selection: [],
      expectedCertificate: nil, expectedSecurityObject: Data([1]), progress: { _ in () },
      antenna: antenna)
    #expect(request.isActive)
    registry.routeMonitor.interrupt()
    registry.routeMonitor.beginScan()
    registry.replace([])
    #expect(!request.isActive)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try request.checkAccess(answerToReset: CardAnswers.passport)
    }
  }

  @Test
  internal func singleRefusedReaderKeepsItsDiagnosisWithoutAField() async {
    let registry = DocumentRegistry()
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    let cases: [(Data, TravelDocumentReader.ReadError)] = [
      (CardAnswers.passport.dropLast(), .communicationInterrupted),
      (CardAnswers.idMeContactless, .notTravelDocument),
    ]
    for (frame, expected) in cases {
      registry.replace([insertion(frame)])
      model.refreshSlots(preferredSlotName: nil)
      await model.readWithStoredCanIfAvailable()
      #expect(!model.isReading)
      #expect(model.slots.isEmpty)
      #expect(model.accessTarget == nil)
      #expect(model.failureMessage == expected.errorDescription)
    }
    registry.replace([])
    model.refreshSlots(preferredSlotName: nil)
    #expect(model.failureMessage == nil)
  }

  @Test
  internal func cancellationBeforeWorkerStartsSkipsReaderPreparation() async throws {
    let request = TravelDocumentReader.Request(
      access: try syntheticNumber(), storedAccess: nil, selection: [],
      expectedCertificate: nil, expectedSecurityObject: nil, progress: { _ in () })
    // The main actor holds the worker until cancellation is published.
    var preparations = 0
    let queued = Task<Void, Never> { @MainActor in
      #expect(throws: TravelDocumentReader.ReadError.communicationInterrupted) {
        try request.prepareReader {
          preparations += 1
          return "reader"
        }
      }
    }
    request.cancelled.withLock { $0 = true }
    await queued.value
    #expect(preparations == 0)
  }

  @Test
  internal func presentingAReadPreservesTheDetailsAuthorizationForMedia() throws {
    let registry = DocumentRegistry()
    let card = insertion(CardAnswers.thalesV51)
    registry.replace([card])
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    let selected = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: card.slotName, registry: registry)
    guard case .allowStoredCan(let permission) = selected else {
      Issue.record("Expected an eligible insertion")
      return
    }
    let number = try syntheticNumber()
    let request = TravelDocumentReader.Request(
      access: number, storedAccess: permission, selection: [],
      expectedCertificate: nil, expectedSecurityObject: nil, progress: { _ in () })
    let inventory = Data("inventory".utf8)
    let capture = TravelDocumentReader.Capture(
      document: TravelDocumentData(
        mrzString: "", parsedMrz: nil, faceImage: nil, signatureImage: nil, dg7Bytes: nil,
        dg11Bytes: nil, dg12Bytes: nil, sodBytes: inventory, sodIntegrity: nil, dataGroups: [],
        dg14Bytes: nil, dg15Bytes: nil, chipAuthentication: nil, activeAuthentication: nil),
      terminal: TravelDocumentProgress(accepted: 1, total: 1))
    let source = TravelDocumentReader.ReadSource.readerSlot(card.slotName, card.documentID)
    let result = try TravelDocumentReader.complete(
      request, capture: capture, source: source, attachment: permission.attachment,
      registry: registry)
    let accepted = model.present(result, access: number)
    #expect(accepted)
    let access = try #require(model.state(for: card.slotName).access)
    let image = access.image(.portrait, securityObject: inventory)
    #expect(image.payload.storedAccess == permission)
    #expect(!image.isAutomatic)
    model.updateState(for: card.slotName) { $0.media = TravelDocumentMedia(pending: [.portrait]) }
    permission.attachment.refused(number)
    model.load(.portrait)
    #expect(model.document == nil)
    let retry = try #require(model.state(for: card.slotName).resumeImage)
    #expect(retry.payload.expectedSecurityObject == inventory)
    #expect(retry.payload.storedAccess == permission)
    registry.replace([insertion(CardAnswers.thalesV51)])
    #expect(image.payload.storedAccess?.isCurrent == false)
    #expect(access.number == nil)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try TravelDocumentReader.complete(
        request, capture: capture, source: source, attachment: permission.attachment,
        registry: registry)
    }
    let reused = model.present(result, access: number)
    #expect(!reused)
  }

  @Test
  internal func readerAccessFollowsOneInsertionAcrossPresentations() throws {
    let registry = DocumentRegistry()
    let card = insertion(CardAnswers.thalesV51)
    let other = insertion(CardAnswers.thalesV51, name: "Other")
    registry.replace([card, other])
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    let source = TravelDocumentReader.ReadSource.readerSlot(card.slotName, card.documentID)
    let owner = try #require(registry.travelAttachment(for: source))
    let peer = try #require(registry.attachment(for: other))
    let number = try syntheticNumber()
    owner.remember(number)
    #expect(peer.accessNumber == nil)
    peer.remember(number)
    model.refreshSlots(preferredSlotName: card.slotName)
    model.clearAll()
    registry.replace([other, card])
    #expect(registry.travelAttachment(for: source)?.accessNumber != nil)
    #expect(registry.travelAttachment(for: .readerSlot(other.slotName, card.documentID)) == nil)
    #expect(registry.travelAttachment(for: .nearField) == nil)
    registry.replace([other])
    #expect(owner.accessNumber == nil)
    owner.remember(number)
    #expect(owner.accessNumber == nil)
    #expect(peer.accessNumber != nil)
    registry.replace([other, card])
    let next = try #require(registry.travelAttachment(for: source))
    #expect(next !== owner)
    #expect(next.accessNumber == nil)
    registry.replace([])
    #expect(peer.accessNumber == nil)
  }

  @Test
  internal func cachedPassportAccessExpiresOnRefusalOrReplacement() throws {
    let registry = DocumentRegistry()
    let card = insertion(CardAnswers.passport)
    registry.replace([card])
    let owner = try #require(registry.attachment(for: card))
    let number = try syntheticNumber()
    let other = try #require(
      CardAccessNumber(
        digits: String(repeating: "2", count: CardAccessNumber.digitCount)))
    owner.remember(number)
    owner.refused(other)
    guard
      case .allowStoredCan(let selection) = TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: card.slotName, registry: registry)
    else {
      Issue.record("A live passport must be reusable")
      return
    }
    #expect(selection.attachment.accessNumber != nil)
    owner.refused(number)
    #expect(selection.attachment.accessNumber == nil)
    owner.remember(number)
    let replacement = insertion(CardAnswers.passport)
    registry.replace([replacement])
    #expect(owner.accessNumber == nil)
    #expect(registry.attachment(for: replacement)?.accessNumber == nil)
  }

  @Test
  internal func aResetRequiresContinuousProofAndHidesTheNumber() throws {
    let card = insertion(CardAnswers.thalesV51)
    let owner = ReaderAttachment(card)
    let live = [card.slotName: card]
    let paused: Set<DocumentID> = [card.documentID]
    var owners = [card.documentID: owner]
    owner.remember(try syntheticNumber())
    try #require(owner.beginReset())
    ReaderAttachment.reconcile(&owners, next: [:], suspended: paused)
    #expect(owner.accessNumber == nil)
    ReaderAttachment.reconcile(&owners, next: live, suspended: [])
    owner.endReset()
    #expect(owner.accessNumber != nil)
    try #require(owner.beginReset())
    ReaderAttachment.reconcile(&owners, next: [:], suspended: paused)
    ReaderAttachment.reconcile(&owners, next: [:], suspended: [])
    ReaderAttachment.reconcile(&owners, next: live, suspended: [])
    owner.endReset()
    #expect(owner.accessNumber == nil)
    #expect(!owner.isCurrent)
    #expect(owners.isEmpty)
  }

  @Test(arguments: [false, true])
  internal func anotherReadCanSupplyTheNumberToAnOpenForm(image: Bool) async throws {
    let registry = DocumentRegistry()
    let card = insertion(CardAnswers.thalesV51)
    let other = insertion(CardAnswers.thalesV50, name: "Second")
    registry.replace([card, other])
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    model.refreshSlots(preferredSlotName: card.slotName)
    await model.readWithStoredCanIfAvailable()
    #expect(!model.hasReaderAccess)
    let inventory = Data([1])
    if image {
      model.updateState(for: card.slotName) { state in
        state.resumeImage = .init(payload: .image(.portrait, securityObject: inventory))
      }
    }
    let owner = try #require(registry.attachment(for: card))
    owner.remember(try syntheticNumber())
    #expect(model.hasReaderAccess)
    let retry = try #require(model.startCachedRead())
    #expect(model.isReading)
    #expect(model.startCachedRead() == nil)
    let payload = try #require(model.state(for: card.slotName).read?.payload)
    #expect(payload.storedAccess?.attachment === owner)
    if image { #expect(payload.expectedSecurityObject == inventory) }
    model.selectedSlotName = other.slotName
    await retry.value
    #expect(retry.isCancelled)
    #expect(owner.accessNumber != nil)
  }

  @Test
  internal func anInterruptedPairedRouteCannotPrepareAnotherReaderCommand() throws {
    let registry = DocumentRegistry()
    registry.replace([insertion(CardAnswers.thalesV51)])
    let request = TravelDocumentReader.Request(
      access: try syntheticNumber(), storedAccess: nil, selection: [],
      expectedCertificate: nil, expectedSecurityObject: nil, progress: { _ in () },
      readerGuard: TravelDocumentReader.ReaderGuard(registry.sessionRoute, registry: registry))
    #expect(request.isActive)
    registry.routeMonitor.interrupt()
    #expect(!request.isActive)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try request.prepareReader {
        Issue.record("A withdrawn route reset a slot")
        return true
      }
    }
  }
}
