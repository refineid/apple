// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Contactless organizational PIN management over NIST P-384 PACE with 2-block
/// (32-byte) nonces: `PACE(PUK)` resets (`PaceHandshake`) and `PACE(PIN1/PIN2)`
/// changes (`PresentAgain`), plus wrong-credential outcomes.
@Suite
internal struct OrganizationPinManagementTests {
  private struct InvalidFixtureCredential: Error {}

  private static let statusSuccess = SyntheticAntennaCard<NistP384>.octets(.success)
  private static let statusFileNotFound = SyntheticAntennaCard<NistP384>.octets(.fileNotFound)
  private static let okReply: (payload: Data, statusWord: Data) = (Data(), statusSuccess)
  private static let notFoundReply: (payload: Data, statusWord: Data) = (Data(), statusFileNotFound)
  private static let twoBlockNonce = Data(repeating: 0x5A, count: 32)
  private static let pukDigits = "12345678"
  private static let currentPin1Digits = "1234"
  private static let newPin1Digits = "5678"
  private static let currentPin2Digits = "123456"
  private static let newPin2Digits = "654321"

  private static func puk(_ digits: String) throws -> PukTransmission {
    guard let value = Puk(digits: digits) else { throw InvalidFixtureCredential() }
    return value.consumeForSingleTransmission()
  }

  private static func pin1(_ digits: String) throws -> Pin1Transmission {
    guard let value = Pin1(digits: digits) else { throw InvalidFixtureCredential() }
    return value.consumeForSingleTransmission()
  }

  private static func pin2(_ digits: String) throws -> Pin2Transmission {
    guard let value = Pin2(digits: digits) else { throw InvalidFixtureCredential() }
    return value.consumeForSingleTransmission()
  }

  private static func orgCard(
    pin role: CredentialRole,
    passwordDigits: String,
    afterPace: [(payload: Data, statusWord: Data)],
    refusedTokenStatusHex: String = SyntheticPaceCardValues.authenticationFailedHex
  ) throws -> SyntheticAntennaCard<NistP384> {
    var config = try PaceEstablishmentTests.organizationCardConfiguration(pin: role)
    config.passwordReference = FineidValues.organizationReference(for: role)
    config.passwordDigits = passwordDigits
    config.nonce = Self.twoBlockNonce
    config.refusedTokenStatusHex = refusedTokenStatusHex
    return SyntheticAntennaCard(
      pace: config,
      refusal: .conditionsNotSatisfied,
      afterPace: afterPace
    )
  }

  @Test
  internal func unblockPin1UsesPacePukTwoBlockNonceAndNewOnlyReset() throws {
    let card = try Self.orgCard(
      pin: .puk,
      passwordDigits: Self.pukDigits,
      afterPace: [Self.okReply, Self.okReply, Self.notFoundReply, Self.okReply]
    )

    let outcome = try OrganizationPinManagement.unblockPin1(
      over: card,
      puk: try Self.puk(Self.pukDigits),
      new: try Self.pin1(Self.newPin1Digits)
    )

    #expect(outcome == .success)
    let resetHeader = try #require(card.secureCard?.receivedHeaders.last)
    #expect(resetHeader == Data([0x0C, 0x2C, 0x02, 0x03]))
  }

  @Test
  internal func unblockPin2EntersEsignDirectoryAndResetsPin2OverPacePuk() throws {
    let card = try Self.orgCard(
      pin: .puk,
      passwordDigits: Self.pukDigits,
      afterPace: [
        Self.okReply, Self.okReply, Self.notFoundReply,
        Self.okReply, Self.okReply, Self.okReply,
      ]
    )

    let outcome = try OrganizationPinManagement.unblockPin2(
      over: card,
      puk: try Self.puk(Self.pukDigits),
      new: try Self.pin2(Self.newPin2Digits)
    )

    #expect(outcome == .success)
    let resetHeader = try #require(card.secureCard?.receivedHeaders.last)
    #expect(resetHeader == Data([0x0C, 0x2C, 0x02, 0x04]))
  }

  @Test
  internal func changePin1AndPin2RePresentCurrentPinOverPaceChannel() throws {
    let pin1Card = try Self.orgCard(
      pin: .pin1,
      passwordDigits: Self.currentPin1Digits,
      afterPace: [Self.okReply, Self.okReply, Self.okReply, Self.notFoundReply, Self.okReply]
    )
    let currentPin1 = try #require(Pin1Entry(digits: Self.currentPin1Digits))
    let pin1Outcome = try OrganizationPinManagement.changePin1(
      over: pin1Card,
      current: currentPin1,
      new: try Self.pin1(Self.newPin1Digits)
    )
    #expect(pin1Outcome == .success)
    #expect(pin1Card.secureCard?.receivedHeaders.last == Data([0x0C, 0x24, 0x00, 0x03]))

    let pin2Card = try Self.orgCard(
      pin: .pin2,
      passwordDigits: Self.currentPin2Digits,
      afterPace: [
        Self.okReply, Self.okReply, Self.notFoundReply,
        Self.okReply, Self.okReply, Self.okReply,
      ]
    )
    let currentPin2 = try #require(Pin2Entry(digits: Self.currentPin2Digits))
    let pin2Outcome = try OrganizationPinManagement.changePin2(
      over: pin2Card,
      current: currentPin2,
      new: try Self.pin2(Self.newPin2Digits)
    )
    #expect(pin2Outcome == .success)
    #expect(pin2Card.secureCard?.receivedHeaders.last == Data([0x0C, 0x24, 0x00, 0x04]))
  }

  @Test
  internal func wrongPukInPaceMapsToWrongCredentialOutcome() throws {
    let card = try Self.orgCard(
      pin: .puk,
      passwordDigits: Self.pukDigits,
      afterPace: [],
      refusedTokenStatusHex: "63C4"
    )

    let outcome = try OrganizationPinManagement.unblockPin1(
      over: card,
      puk: try Self.puk("87654321"),
      new: try Self.pin1(Self.newPin1Digits)
    )
    let expected = try #require(RetryCount(attemptsRemaining: 4))
    #expect(outcome == .wrongCredential(remaining: expected))
  }
}
