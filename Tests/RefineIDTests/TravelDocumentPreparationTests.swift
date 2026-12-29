// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentPreparationTests {
  private func insertion(_ frame: Data) -> LocalInsertion {
    LocalInsertion(
      observation: ReaderSlotObservation(name: "Reader", state: .validCard, answerToReset: frame))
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
      await model.readWithStoredCanIfAvailable {
        Issue.record("An ineligible reader looked up credentials")
        return []
      }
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
    let result = try request.accept(capture, source: source, binding: card.documentID)
    let accepted = model.present(result, access: number)
    #expect(accepted)
    let access = try #require(model.state(for: card.slotName).access)
    let image = access.image(.portrait, securityObject: inventory)
    #expect(image.payload.storedAccess == permission)
    #expect(!image.isAutomatic)
    registry.replace([insertion(CardAnswers.thalesV51)])
    #expect(image.payload.storedAccess?.isCurrent == false)
    let reused = model.present(result, access: number)
    #expect(!reused)
  }
}
