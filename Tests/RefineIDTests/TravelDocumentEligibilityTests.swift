// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentEligibilityTests {
  @Test("automatic travel reads require an eligible ATR")
  internal func automaticReadPolicy() {
    typealias Policy = TravelDocumentReader.AutoReadPolicy
    let unknown = WireHex.data("3B00")
    #expect(Policy.evaluate(answerToReset: Data()) == .requireManualCan)
    #expect(Policy.evaluate(answerToReset: unknown) == .requireManualCan)
    #expect(Policy.evaluate(answerToReset: CardAnswers.idMe) == .blockedNotTravelDocument)
    #expect(Policy.evaluate(answerToReset: CardAnswers.thalesV51) == .allowStoredCan)
    #if os(iOS)
      #expect(Policy.evaluate(answerToReset: CardAnswers.passport) == .requireManualCan)
    #else
      #expect(Policy.evaluate(answerToReset: CardAnswers.passport) == .allowStoredCan)
    #endif
    let missingCheckByte = CardAnswers.passport.dropLast()
    #expect(Policy.evaluate(answerToReset: missingCheckByte) == .blockedNotTravelDocument)
  }

  @Test
  internal func eligibilityStaysWithTheSelectedReader() {
    let registry = DocumentRegistry()
    let blocked = LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Organization", state: .validCard, answerToReset: CardAnswers.idMe))
    let citizen = LocalInsertion(
      observation: ReaderSlotObservation(
        name: "Citizen", state: .validCard, answerToReset: CardAnswers.thalesV51))
    registry.replace([blocked, citizen])
    #expect(
      TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: blocked.slotName, registry: registry) == .blockedNotTravelDocument)
    #expect(
      TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: citizen.slotName, registry: registry) == .allowStoredCan)
  }
}
