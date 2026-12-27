// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Scripts contain only counter-safe requests.
///
/// A credential or signing
/// command fails the test even if the operation ultimately returns an error.
@Suite
internal struct ActivationGateTests {
  private typealias Fixture = EstonianEidTestFixture

  private enum Operation: CaseIterable {
    case verifyFirst
    case verifySecond
    case changeFirst
    case changeSecond
    case resetFirst
    case resetSecond
    case sign
  }

  private struct InvalidFixture: Error {}

  private static func attempt(_ operation: Operation, on card: CardOperations) throws {
    let lengths = CardPinLengths.notListed(numbering: .citizen)
    guard let first = Pin1(digits: FineidTestVector.Entry.pin1.rawValue),
      let second = Pin2(digits: FineidTestVector.Entry.sixDigits.rawValue),
      let code = Puk(digits: FineidTestVector.Entry.puk.rawValue)
    else { throw InvalidFixture() }
    switch operation {
    case .verifyFirst:
      try card.verifyPin1(first.consumeForSingleTransmission())

    case .verifySecond:
      try card.verifyPin2(second.consumeForSingleTransmission())

    case .changeFirst:
      guard let new = Pin1(digits: FineidTestVector.Entry.changedPin1.rawValue) else {
        throw InvalidFixture()
      }
      try card.changePin1(
        current: first.consumeForSingleTransmission(), new: new.consumeForSingleTransmission(),
        lengths: lengths)

    case .changeSecond:
      guard let new = Pin2(digits: FineidTestVector.Entry.changedPin2.rawValue) else {
        throw InvalidFixture()
      }
      try card.changePin2(
        current: second.consumeForSingleTransmission(), new: new.consumeForSingleTransmission(),
        lengths: lengths)

    case .resetFirst:
      try card.unblockPin1(
        puk: code.consumeForSingleTransmission(), new: first.consumeForSingleTransmission(),
        lengths: lengths)

    case .resetSecond:
      try card.unblockPin2(
        puk: code.consumeForSingleTransmission(), new: second.consumeForSingleTransmission(),
        lengths: lengths)

    case .sign:
      _ = try card.computeQualifiedSignature(
        overDigest: Data(repeating: 0, count: 32),
        algorithm: SigningAlgorithm(hash: .sha256, scheme: .ecdsa),
        expectedSignatureLength: nil)
    }
  }

  private static func record(_ role: CredentialRole, changed: Bool) -> (CommandApdu, ResponseApdu) {
    (
      CommandApdu.readCredentialAttributes(role: role, references: .citizen),
      ResponseApdu(payload: Fixture.pinChangedFlagResponse(changed: changed), statusWord: .success)
    )
  }

  @Test
  internal func aPukChannelSpendsEachActivationTargetOnceAcrossCopies() throws {
    let needs = CardActivationNeeds(pin1: true, pin2: true)
    let operations = CardOperations(
      channel: TypedScriptedChannel(exchanges: []), openedWith: .puk, reset: .activation(needs))
    let copy = operations
    for role in [CredentialRole.pin1, .pin2] {
      try operations.requirePinUpdate(
        .activation, role: role, numbering: .organization, scheme: .activationCodeIsPuk)
      #expect(throws: ActivationGateError.unconfirmed) {
        try copy.requirePinUpdate(
          .activation, role: role, numbering: .organization, scheme: .activationCodeIsPuk)
      }
    }
  }

  @Test(arguments: [false, true])
  internal func aPartlySpentPin2IsStillAtIssuance(firstChanged: Bool) throws {
    let counter = CommandApdu.readRetryCounter(role: .pin2, references: .citizen)
    let spent = try Fixture.remaining(RetryCount.pristineAllowance - 1)
    for operation in Operation.allCases {
      var script = [
        (counter, ResponseApdu.status(spent)),
        Self.record(.pin1, changed: firstChanged),
      ]
      if firstChanged { script.append(Self.record(.pin2, changed: false)) }
      let channel = TypedScriptedChannel(exchanges: script)
      let card = CardOperations(channel: channel, numbering: .citizen)
      _ = try card.probeRetryCounter(role: .pin2)
      #expect(throws: ActivationGateError.activationRequired) {
        try Self.attempt(operation, on: card)
      }
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func normalPinCannotBePassedAsAnActivationCode() {
    let channel = TypedScriptedChannel(exchanges: [])
    let card = CardOperations(channel: channel, numbering: .citizen)
    #expect(throws: CardOperationError.pinLengthRefused(.pin1)) {
      guard let first = Pin1(digits: FineidTestVector.Entry.pin1.rawValue),
        let new = Pin1(digits: FineidTestVector.Entry.changedPin1.rawValue)
      else {
        throw InvalidFixture()
      }
      try card.changePin1(
        current: first.consumeForSingleTransmission(), new: new.consumeForSingleTransmission(),
        lengths: .notListed(numbering: .citizen), purpose: .activation)
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func aBlockedPin1StopsPin2PaceBeforeGeneralAuthenticate() throws {
    var configuration = try PaceEstablishmentTests.organizationCardConfiguration(pin: .pin2)
    configuration.otherPinStatus = .authenticationBlocked
    let card = SyntheticPaceCard(configuration)
    #expect(throws: ActivationGateError.activationRequired) {
      guard let pin = Pin2(digits: PaceEstablishmentTests.organizationPinDigits) else {
        throw InvalidFixture()
      }
      _ = try PaceEstablishment(channel: card).establish(
        with: PacePassword(pin2: pin.consumeForSingleTransmission()))
    }
    #expect(card.generalAuthenticateCount == 0)
  }

  @Test
  internal func anInterruptedChangeProbeNeverTriggersFallbackOrVerify() {
    let channel = TypedScriptedChannel(exchanges: [
      (
        CommandApdu.readCredentialAttributes(role: .pin1, references: .citizen),
        ResponseApdu.status(.securityNotSatisfied)
      )
    ])
    let card = CardOperations(channel: channel, numbering: .citizen)
    #expect(throws: ActivationGateError.unconfirmed) {
      try Self.attempt(.verifySecond, on: card)
    }
    #expect(channel.isExhausted)
  }
}
