// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// The credential flows on the organization card, driven through
/// `CardOperations` over a scripted channel: bare typed-length blocks
/// under the FINEID S4-2 v4.0 §4.2 numbering, and the two-command
/// unblock (S4-2 v4.0 §4.3.2; Idemia organizational cards
/// specification §4.1.6-4.1.7).
@Suite
internal struct OrganizationCredentialTests {
  @Test
  internal func verifyPin1SendsTheBareTypedBlock() throws {
    let channel = try TypedScriptedChannel(
      activated: .organization, [(.verify(.organizationPinAuth, .pin1), .status(.success))]
    )
    let operations = CardOperations(channel: channel)
    guard let pin = Pin1(digits: FineidTestVector.Entry.pin1.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    try operations.verifyPin1(pin.consumeForSingleTransmission())
    #expect(channel.isExhausted)
  }

  @Test
  internal func changePin1SendsBothBlocksBare() throws {
    let channel = try TypedScriptedChannel(
      activated: .organization,
      [(.change(.organizationPinAuth, current: .pin1, new: .changedPin1), .status(.success))]
    )
    let operations = CardOperations(channel: channel)
    guard
      let current = Pin1(digits: FineidTestVector.Entry.pin1.rawValue),
      let new = Pin1(digits: FineidTestVector.Entry.changedPin1.rawValue)
    else {
      Issue.record("valid PIN failed to construct")
      return
    }
    try operations.changePin1(
      current: current.consumeForSingleTransmission(),
      new: new.consumeForSingleTransmission(),
      lengths: .notListed(numbering: .organization)
    )
    #expect(channel.isExhausted)
  }

  @Test
  internal func unblockRunsTheTwoCommandSequence() throws {
    // VERIFY of the unblock credential as its own object, then RESET
    // RETRY COUNTER with P1 02 carrying only the new PIN.
    let channel = try TypedScriptedChannel(
      activated: .organization,
      [
        (.verify(.organizationPuk, .puk), .status(.success)),
        (.resetAfterPukVerification(.organizationPinAuth, new: .changedPin1), .status(.success)),
      ]
    )
    let operations = CardOperations(channel: channel)
    guard
      let puk = Puk(digits: FineidTestVector.Entry.puk.rawValue),
      let new = Pin1(digits: FineidTestVector.Entry.changedPin1.rawValue)
    else {
      Issue.record("valid credential failed to construct")
      return
    }
    try operations.unblockPin1(
      puk: puk.consumeForSingleTransmission(),
      new: new.consumeForSingleTransmission(),
      lengths: .notListed(numbering: .organization)
    )
    #expect(channel.isExhausted)
  }

  @Test
  internal func unblockStopsWhenTheCodeIsRefused() throws {
    // A refused code ends the flow before the reset: the exhausted
    // script proves no second command went out.
    let remaining = try #require(RetryCount(attemptsRemaining: RetryCount.lowAttemptCeiling + 1))
    let channel = try TypedScriptedChannel(
      activated: .organization,
      [(.verify(.organizationPuk, .puk), .status(.pinIncorrect(remaining: remaining)))]
    )
    let operations = CardOperations(channel: channel)
    guard
      let puk = Puk(digits: FineidTestVector.Entry.puk.rawValue),
      let new = Pin1(digits: FineidTestVector.Entry.changedPin1.rawValue)
    else {
      Issue.record("valid credential failed to construct")
      return
    }
    do {
      try operations.unblockPin1(
        puk: puk.consumeForSingleTransmission(),
        new: new.consumeForSingleTransmission(),
        lengths: .notListed(numbering: .organization)
      )
      Issue.record("expected pinRejected")
    } catch let error as CardOperationError {
      #expect(error == .pinRejected(remaining: remaining))
    } catch {
      Issue.record("unexpected error type")
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func unblockPin2TargetsThePinSigObject() throws {
    let channel = try TypedScriptedChannel(
      activated: .organization,
      [
        (
          .command(.selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1)),
          .status(.success)
        ),
        (.command(.selectApplication(.esignDirectory)), .status(.success)),
        (.verify(.organizationPuk, .puk), .status(.success)),
        (.resetAfterPukVerification(.organizationPinSig, new: .changedPin2), .status(.success)),
      ]
    )
    let operations = CardOperations(channel: channel)
    guard
      let puk = Puk(digits: FineidTestVector.Entry.puk.rawValue),
      let new = Pin2(digits: FineidTestVector.Entry.changedPin2.rawValue)
    else {
      Issue.record("valid credential failed to construct")
      return
    }
    try operations.unblockPin2(
      puk: puk.consumeForSingleTransmission(),
      new: new.consumeForSingleTransmission(),
      lengths: .notListed(numbering: .organization)
    )
    #expect(channel.isExhausted)
  }

  @Test
  internal func twelveDigitPin1IsSentUnpadded() throws {
    // The organization card takes PIN 1 at 4-12 digits, like the
    // citizen card; the block is the twelve typed digits, Lc twelve.
    let channel = try TypedScriptedChannel(
      activated: .organization, [(.verify(.organizationPinAuth, .longestPin), .status(.success))]
    )
    let operations = CardOperations(channel: channel)
    guard let pin = Pin1(digits: FineidTestVector.Entry.longestPin.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    try operations.verifyPin1(pin.consumeForSingleTransmission())
    #expect(channel.isExhausted)
  }

  @Test
  internal func twelveDigitPin2IsSentUnpadded() throws {
    // PIN 2 at 4-12 digits, under the PIN SIG reference.
    let channel = try TypedScriptedChannel(
      activated: .organization, [(.verify(.organizationPinSig, .longestPin), .status(.success))]
    )
    let operations = CardOperations(channel: channel)
    guard let pin = Pin2(digits: FineidTestVector.Entry.longestPin.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    try operations.verifyPin2(pin.consumeForSingleTransmission())
    #expect(channel.isExhausted)
  }

  @Test
  internal func thirteenDigitPinIsRefusedBeforeAnyCommand() {
    // Thirteen digits never become a PIN, so no command can carry them.
    let thirteen = String(repeating: "1", count: Pin1.maximumDigitCount + 1)
    #expect(Pin1Entry(digits: thirteen) == nil)
    #expect(Pin2Entry(digits: thirteen) == nil)
  }
}
