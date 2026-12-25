// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Contactless CAN-PACE inspection (including citizen PUK status probe) and
/// transactional contactless unblock/change workflows with reset on exit.
@Suite
internal struct ContactlessPinManagementTests {
  private struct InvalidFixtureCredential: Error {}

  private static let statusSuccess = SyntheticAntennaCard<BrainpoolP384r1>.octets(.success)
  private static let statusNotFound = SyntheticAntennaCard<BrainpoolP384r1>.octets(.fileNotFound)
  private static let okReply: (payload: Data, statusWord: Data) = (Data(), statusSuccess)
  private static let notFoundReply: (payload: Data, statusWord: Data) = (Data(), statusNotFound)
  private static let fiveRetriesReply: (payload: Data, statusWord: Data) = (
    Data(), Data([0x63, 0xC5])
  )
  private static let oneRetryReply: (payload: Data, statusWord: Data) = (
    Data(), Data([0x63, 0xC1])
  )
  private static let pukFiveRetriesContainer: (payload: Data, statusWord: Data) = (
    Data([0xDF, 0x21, 0x04, 0x05, 0xFF, 0xA5, 0x01]), statusSuccess
  )
  private static let canDigits = "654321"
  private static let wrongCanDigits = "111111"
  private static let pukDigits = "12345678"
  private static let currentPin1Digits = "1234"
  private static let newPin1Digits = "5678"

  private static func puk(_ digits: String) throws -> PukTransmission {
    guard let value = Puk(digits: digits) else { throw InvalidFixtureCredential() }
    return value.consumeForSingleTransmission()
  }

  private static func pin1(_ digits: String) throws -> Pin1Transmission {
    guard let value = Pin1(digits: digits) else { throw InvalidFixtureCredential() }
    return value.consumeForSingleTransmission()
  }

  private static func citizenCanCard(
    afterPace: [(payload: Data, statusWord: Data)]
  ) throws -> SyntheticAntennaCard<BrainpoolP384r1> {
    let mappingScalar = try #require(
      U384(bigEndianBytes: Data(repeating: 0x05, count: 48))
    )
    let agreementScalar = try #require(
      U384(bigEndianBytes: Data(repeating: 0x07, count: 48))
    )
    let config = SyntheticPaceCard<BrainpoolP384r1>.Configuration(
      passwordDigits: Self.canDigits,
      passwordReference: 0x02,
      domainParameter: 0x10,
      nonce: Data(repeating: 0x33, count: 16),
      mappingScalar: mappingScalar,
      agreementScalar: agreementScalar,
      cardAccess: CardAccessFixture.citizenCard
    )
    return SyntheticAntennaCard(
      pace: config,
      refusal: .securityNotSatisfied,
      afterPace: afterPace
    )
  }

  @Test
  internal func inspectContactlessProbesCitizenPukAndCallsExitHook() throws {
    // Post-PACE SM sequence for ContactlessInspection.inspect:
    // 1. selectPkcs15Application (openCanSecureChannel) -> 9000
    // 2. readCardIdentitySerials:
    //    - resolveCredentialReferences -> VERIFY PIN1 citizen -> 63C5
    //    - readChipSerial -> select EF.TokenInfo -> 6A82 (serials nil)
    // 3. selectCardApplication -> 9000
    // 4. probeRetryCounter(.pin2) -> VERIFY PIN2 -> 63C5
    // 5. probeRetryCounter(.puk) -> GET DATA 83 -> DF21 04 05 FF A5 01 + 9000
    let card = try Self.citizenCanCard(afterPace: [
      Self.okReply,
      Self.fiveRetriesReply,
      Self.notFoundReply,
      Self.okReply,
      Self.fiveRetriesReply,
      Self.pukFiveRetriesContainer,
    ])
    let accessNumber = try #require(CardAccessNumber(digits: Self.canDigits))
    var resetCount = 0

    let snapshot = try ContactlessInspection.inspect(
      over: card,
      accessNumber: accessNumber,
      onExit: { resetCount += 1 }
    )
    let five = try #require(RetryCount(attemptsRemaining: 5))
    #expect(snapshot.numbering == .citizen)
    #expect(snapshot.pin1 == .remaining(five))
    #expect(snapshot.pin2 == .remaining(five))
    #expect(snapshot.puk == .remaining(five))
    #expect(!snapshot.pin2RequiresChange)
    #expect(resetCount == 1)
  }

  @Test
  internal func unblockPin1RunsInsideCanPaceAndResetsCardOnExit() throws {
    // Post-PACE SM sequence for ContactlessPinManagement.unblockPin1:
    // 1. selectPkcs15Application (openCanSecureChannel) -> 9000
    // 2. readCardIdentitySerials -> VERIFY PIN1 -> 63C5, EF.TokenInfo -> 6A82 (x2)
    // 3. selectCardApplication -> 9000
    // 4. readCardPinLengths -> selectCardApplication -> 9000, EF.AOD -> 6A82
    // 5. checkFloor(.puk) -> GET DATA 83 -> 5 retries
    // 6. unblockPin1 -> RESET RETRY COUNTER P1=00 P2=11 -> 9000
    let card = try Self.citizenCanCard(afterPace: [
      Self.okReply,
      Self.fiveRetriesReply,
      Self.notFoundReply,
      Self.okReply,
      Self.okReply,
      Self.notFoundReply,
      Self.pukFiveRetriesContainer,
      (EstonianEidTestFixture.pinChangedFlagResponse(changed: true), Self.statusSuccess),
      (EstonianEidTestFixture.pinChangedFlagResponse(changed: true), Self.statusSuccess),
      Self.okReply,
    ])
    let accessNumber = try #require(CardAccessNumber(digits: Self.canDigits))
    var resetCount = 0

    let report = try ContactlessPinManagement.unblockPin1(
      over: card,
      accessNumber: accessNumber,
      puk: try Self.puk(Self.pukDigits),
      new: try Self.pin1(Self.newPin1Digits),
      onExit: { resetCount += 1 }
    )

    #expect(report.outcome == .success)
    #expect(report.numbering == .citizen)
    #expect(card.secureCard?.receivedHeaders.last == Data([0x0C, 0x2C, 0x00, 0x11]))
    #expect(resetCount == 1)
  }

  @Test
  internal func wrongCanAndLowRetryFloorStillResetCardWithoutSpendingCredential() throws {
    let wrongCanCard = try Self.citizenCanCard(afterPace: [])
    let wrongCan = try #require(CardAccessNumber(digits: Self.wrongCanDigits))
    var wrongCanResets = 0
    let wrongCanReport = try ContactlessPinManagement.unblockPin1(
      over: wrongCanCard,
      accessNumber: wrongCan,
      puk: try Self.puk(Self.pukDigits),
      new: try Self.pin1(Self.newPin1Digits),
      onExit: { wrongCanResets += 1 }
    )
    #expect(wrongCanReport.outcome == .accessNumberRejected)
    #expect(wrongCanResets == 1)

    let lowFloorCard = try Self.citizenCanCard(afterPace: [
      Self.okReply,
      Self.oneRetryReply,
      Self.notFoundReply,
      Self.okReply,
      Self.okReply,
      Self.notFoundReply,
    ])
    let validCan = try #require(CardAccessNumber(digits: Self.canDigits))
    var lowFloorResets = 0
    let lowFloorReport = try ContactlessPinManagement.changePin1(
      over: lowFloorCard,
      accessNumber: validCan,
      current: try Self.pin1(Self.currentPin1Digits),
      new: try Self.pin1(Self.newPin1Digits),
      onExit: { lowFloorResets += 1 }
    )
    let one = try #require(RetryCount(attemptsRemaining: 1))
    #expect(lowFloorReport.outcome == .retryFloorRefused(.refuseLowAttempts, .remaining(one)))
    // CHANGE REFERENCE DATA (INS 0x24) must never have been sent.
    let sentChange =
      lowFloorCard.secureCard?.receivedHeaders.contains { header in header[1] == 0x24 } ?? false
    #expect(!sentChange)
    #expect(lowFloorResets == 1)
  }
}
