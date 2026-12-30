// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

@Suite
@MainActor
internal struct ReaderAttachmentTests {
  internal enum ResetObservation: CaseIterable {
    case probing
    case removed
    case restored
  }

  private func syntheticNumber() throws -> CardAccessNumber {
    let digits = String(repeating: "1", count: CardAccessNumber.digitCount)
    return try #require(CardAccessNumber(digits: digits))
  }

  private func insertion() -> LocalInsertion {
    LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Reader", state: .validCard, answerToReset: CardAnswers.thalesV51))
  }

  @Test
  internal func aQueuedReadCannotReuseRefusedAccess() throws {
    let card = insertion()
    let owner = ReaderAttachment(card)
    let number = try syntheticNumber()
    let source = TravelDocumentReader.ReadSource.readerSlot(card.slotName, card.documentID)
    let fresh = TravelDocumentReader.Target(source: source, pairedRoute: nil)
    var queued = fresh
    owner.remember(number)
    queued.borrowedFrom = owner.borrow
    try queued.checkBorrowedAccess(number, on: owner)
    owner.refused(number)
    #expect(throws: TravelDocumentReader.ReadError.accessKeyRejected) {
      try queued.checkBorrowedAccess(number, on: owner)
    }
    owner.remember(number)
    #expect(throws: TravelDocumentReader.ReadError.accessKeyRejected) {
      try queued.checkBorrowedAccess(number, on: owner)
    }
    try fresh.checkBorrowedAccess(number, on: owner)
    let replacement = ReaderAttachment(insertion())
    replacement.remember(number)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try queued.checkBorrowedAccess(number, on: replacement)
    }
  }

  @Test(arguments: [false, true])
  internal func workerStopsWhenBorrowedAccessExpiresDuringPreparation(refused: Bool) throws {
    let owner = ReaderAttachment(insertion())
    let number = try syntheticNumber()
    owner.remember(number)
    let request = TravelDocumentReader.Request(
      access: number, storedAccess: nil, selection: [.portrait],
      expectedCertificate: nil, expectedSecurityObject: nil, progress: { _ in () },
      lease: owner.accessLease)
    #expect(request.isActive)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try request.prepareReader {
        if refused {
          owner.refused(number)
          owner.remember(number)
        } else {
          owner.retire()
        }
        return true
      }
    }
    #expect(!request.isActive)
    #expect(throws: TravelDocumentReader.ReadError.noCardPresent) {
      try request.checkAccess(answerToReset: CardAnswers.thalesV51)
    }
  }

  @Test
  internal func manualImageRetryStillBelongsToTheDetailsReader() {
    let registry = DocumentRegistry()
    let card = insertion()
    registry.replace([card])
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    model.refreshSlots(preferredSlotName: card.slotName)
    let original = ReaderAttachment(card)
    model.updateState(for: card.slotName) { state in
      state.access = .init(antennaNumber: nil, reader: original, storedAccess: nil)
      state.resumeImage = .init(payload: .image(.portrait, securityObject: Data([1])))
    }
    model.discardExpiredRetry(for: card.slotName)
    #expect(model.state(for: card.slotName).resumeImage != nil)
    original.retire()
    model.discardExpiredRetry(for: card.slotName)
    #expect(model.state(for: card.slotName).resumeImage == nil)
  }

  @Test(arguments: [false, true])
  internal func newEntryReopensDetailsAfterAnUnsettledReset(automatic: Bool) throws {
    let registry = DocumentRegistry()
    let card = insertion()
    registry.replace([card])
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    model.refreshSlots(preferredSlotName: card.slotName)
    guard
      case .allowStoredCan(let expired) = TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: card.slotName, registry: registry)
    else {
      Issue.record("Expected an eligible insertion")
      return
    }
    model.updateState(for: card.slotName) { state in
      state.resumeImage = .init(
        payload: .image(.portrait, securityObject: Data([1]), storedAccess: expired),
        borrowedFrom: expired.attachment.borrow)
    }
    expired.attachment.retire()
    if automatic {
      let next = try #require(registry.attachment(for: card))
      next.remember(try syntheticNumber())
      _ = try #require(model.startCachedRead())
    } else {
      model.read(access: try syntheticNumber())
    }
    defer { model.clearAll() }
    let state = model.state(for: card.slotName)
    #expect(state.resumeImage == nil)
    let read = try #require(state.read)
    #expect((read.borrowedFrom != nil) == automatic)
    #expect(read.isAutomatic == automatic)
    #expect(read.payload.expectedSecurityObject == nil)
    #expect(read.payload.storedAccess?.attachment !== expired.attachment)
  }

  @Test(arguments: ResetObservation.allCases)
  internal func aResetRequiresContinuousProofAndHidesTheNumber(_ observation: ResetObservation)
    throws
  {
    let card = insertion()
    let owner = ReaderAttachment(card)
    var owners = [card.documentID: owner]
    owner.remember(try syntheticNumber())
    try #require(owner.beginReset())
    if observation != .probing {
      ReaderAttachment.reconcile(&owners, next: [:], suspended: [card.documentID])
      #expect(owner.accessNumber == nil)
    }
    owner.endReset {
      // A probing slot can still have an earlier valid observation in the registry.
      if observation == .removed { ReaderAttachment.reconcile(&owners, next: [:], suspended: []) }
      ReaderAttachment.reconcile(&owners, next: [card.slotName: card], suspended: [])
      return observation != .probing
    }
    #expect((owner.accessNumber != nil) == (observation == .restored))
    #expect(owner.isCurrent == (observation == .restored))
    if observation == .removed { #expect(owners.isEmpty) }
  }
}
