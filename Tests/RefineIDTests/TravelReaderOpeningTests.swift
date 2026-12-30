// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

@Suite
internal struct TravelReaderOpeningTests {
  /// Answer the contact reader through the first GENERAL AUTHENTICATE.
  private final class ContactCard: CardChannel {
    var readChunkLength: ReadChunkLength { .plain }
    let refuseAt: UInt8
    let status: StatusWord
    private(set) var commands: [UInt8] = []

    init(refuseAt: UInt8, status: StatusWord) {
      self.refuseAt = refuseAt
      self.status = status
    }

    func transmit(_ payload: Data) throws -> Data {
      let instruction = try #require(payload.dropFirst().first)
      commands.append(instruction)
      switch instruction {
      case Iso7816Values.insSelect:
        return WireHex.data("9000")

      case Iso7816Values.insReadBinary:
        // EF.CardAccess with a single generic-mapping entry (parameter 16).
        return WireHex.data("31143012060A04007F000702020402040201020201109000")

      case Iso7816Values.insManageSecurityEnvironment, PaceValues.insGeneralAuthenticate:
        if instruction != refuseAt { return WireHex.data("9000") }
        return withUnsafeBytes(of: status.encoded.bigEndian) { Data($0) }

      default:
        Issue.record("Unexpected command after reader refusal")
        throw CancellationError()
      }
    }
  }

  @Test
  @MainActor
  internal func selectedContactCannotFallBackToAnotherReaderOrTheAntenna() throws {
    let model = TravelDocumentModel(expectedCertificate: nil, registry: DocumentRegistry())
    let first = TravelTab(
      documentID: DocumentID(), slotName: "USB", title: "USB", isContactless: false,
      supportsCanTravelDocument: true)
    let other = TravelTab(
      documentID: DocumentID(), slotName: "Other", title: "Other", isContactless: true,
      supportsCanTravelDocument: true)
    model.applyAttachedSlots([other, first], preferredSlotName: first.slotName)
    var live = [first.slotName: first.documentID, other.slotName: other.documentID]
    let target = try #require(model.accessTarget(in: live, nearField: true))
    func selected() -> TravelDocumentReader.ReadSource? {
      model.readSource(slot: target.slot, document: target.document, in: live, nearField: true)
    }
    guard case .readerSlot(let name, let identifier) = selected() else {
      Issue.record("Expected a contact slot")
      return
    }
    #expect(name == first.slotName)
    #expect(identifier == first.documentID)
    live[first.slotName] = DocumentID()
    #expect(selected() == nil)
    live.removeValue(forKey: first.slotName)
    #expect(selected() == nil)
    model.clearAll()
    live.removeAll()
    #expect(selected() == nil)
  }

  @Test("An access field expires on tab change, replacement or closing the view")
  @MainActor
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

  @Test
  internal func theAntennaSelectsTheRootOnlyOnceBeforeCardAccess() throws {
    let card = ContactCard(
      refuseAt: Iso7816Values.insManageSecurityEnvironment, status: .wrongLength)
    let digits = String(repeating: "1", count: CardAccessNumber.digitCount)
    let request = TravelDocumentReader.Request(
      access: try #require(CardAccessNumber(digits: digits)), storedAccess: nil,
      selection: [], expectedCertificate: nil, expectedSecurityObject: nil,
      progress: { _ in Issue.record("Unexpected progress") })
    #expect(throws: (any Error).self) {
      try request.read(card, via: .nearField, answerToReset: CardAnswers.thalesV51, message: nil)
    }
    #expect(
      card.commands == [
        Iso7816Values.insSelect, Iso7816Values.insSelect,
        Iso7816Values.insReadBinary, Iso7816Values.insManageSecurityEnvironment,
      ])
  }

  @Test
  internal func aContactRefusalStopsOnThatCommand() throws {
    let cases: [(StatusWord, TravelDocumentReader.ReadError)] = [
      (.conditionsNotSatisfied, .readFailed),
      (.wrongLength, .readFailed),
      (.referenceDataNotFound, .readFailed),
      (.authenticationFailed, .accessKeyRejected),
      (.staleSecureChannel, .communicationInterrupted),
    ]
    for refusal in [Iso7816Values.insManageSecurityEnvironment, PaceValues.insGeneralAuthenticate] {
      for (status, expected) in cases {
        let card = ContactCard(refuseAt: refusal, status: status)
        let digits = String(repeating: "1", count: CardAccessNumber.digitCount)
        let request = TravelDocumentReader.Request(
          access: try #require(CardAccessNumber(digits: digits)), storedAccess: nil,
          selection: .images, expectedCertificate: nil, expectedSecurityObject: nil,
          progress: { _ in Issue.record("No file was verified") })
        do {
          _ = try request.read(
            card, via: .readerSlot("USB", DocumentID()),
            answerToReset: CardAnswers.thalesV51, message: nil)
          Issue.record("The card rejected the opening")
        } catch {
          #expect(error as? PaceEstablishment.Failure == .cardRejected(status))
          #expect(TravelDocumentReader.classifyError(error) == expected)
        }
        #expect(card.commands.last == refusal)
        #expect(card.commands.filter { $0 == refusal }.count == 1)
        #expect(!card.commands.contains(Iso7816Values.insVerify))
      }
    }
  }

  @Test
  @MainActor
  internal func onlyRejectedManualReaderEntryPromptsForCorrection() {
    let registry = DocumentRegistry()
    let model = TravelDocumentModel(expectedCertificate: nil, registry: registry)
    let slot = "USB"
    let inserted = LocalInsertion(
      observation: ReaderSlotObservation(
        name: slot, state: .validCard, answerToReset: CardAnswers.thalesV51))
    registry.replace([inserted])
    model.refreshSlots(preferredSlotName: slot)
    #expect(model.activeSlotName == slot)
    for reason in [
      PaceEstablishment.Failure.cardRejected(.authenticationFailed), .authenticationTokenMismatch,
    ] {
      let rejection = TravelDocumentReader.classifyError(reason)
      model.updateState(for: slot) { $0.failure = .reader(rejection, entered: false) }
      #expect(model.canCorrection == nil)
      model.updateState(for: slot) { $0.failure = .reader(rejection, entered: true) }
      #expect(model.canCorrection == String(localized: "Incorrect CAN."))
    }
    model.updateState(for: slot) { $0.failure = .reader(.communicationInterrupted, entered: true) }
    #expect(model.canCorrection == nil)
    #expect(
      model.failureMessage
        == TravelDocumentReader.ReadError.communicationInterrupted.errorDescription)
    model.updateState(for: slot) { $0.failure = .incorrectCAN }
    model.clearAll()
    #expect(model.canCorrection == nil)
  }

  @Test
  internal func aFailedHandshakeDoesNotProveTheDocumentLacksTravelData() {
    for failure in [
      PaceEstablishment.Failure.cardAccessUnreadable, .noSupportedSuite,
      .cardAccessMalformed(.notSecurityInfos), .cardRejected(.fileNotFound),
    ] {
      #expect(TravelDocumentReader.classifyError(failure) == .readFailed)
    }
    for status in [StatusWord.fileNotFound, .conditionsNotSatisfied, .securityNotSatisfied] {
      #expect(
        TravelDocumentReader.classifyError(CardOperationError.selectRejected(status)) == .readFailed
      )
    }
    #expect(
      TravelDocumentReader.classifyError(CardOperationError.travelDocumentNotPresent)
        == .notTravelDocument)
    #expect(
      TravelDocumentReader.classifyError(PaceEstablishment.Failure.authenticationTokenMismatch)
        == .accessKeyRejected)
  }
}
