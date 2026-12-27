// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Classification of the card's answers to credential updates, driven
/// through `CardOperations` over a scripted channel: accept, count
/// down, blocked, invalidated, and the residual case.
///
/// A change or unblock is addressed under the numbering its
/// `CardPinLengths` was mapped by; a VERIFY leads with the counter-safe
/// reference-numbering probe (S1 v4.2 §3.5.1.1), and a recognised
/// citizen answer resolves the session in one exchange.
@Suite
internal struct CredentialUpdateClassificationTests {
  @Test
  internal func changeSucceedsOnSuccessStatus() throws {
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.change(.citizenPin1, current: .pin1, new: .changedPin1), .status(.success))
      ])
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
      lengths: .notListed(numbering: .citizen)
    )
    #expect(channel.isExhausted)
  }

  @Test
  internal func changeRejectionCarriesTheRetryCounter() throws {
    let remaining = try #require(RetryCount(attemptsRemaining: RetryCount.lowAttemptCeiling + 1))
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (
          .change(.citizenPin1, current: .pin1, new: .changedPin1),
          .status(.pinIncorrect(remaining: remaining))
        )
      ])
    let operations = CardOperations(channel: channel)
    guard
      let current = Pin1(digits: FineidTestVector.Entry.pin1.rawValue),
      let new = Pin1(digits: FineidTestVector.Entry.changedPin1.rawValue)
    else {
      Issue.record("valid PIN failed to construct")
      return
    }
    do {
      try operations.changePin1(
        current: current.consumeForSingleTransmission(),
        new: new.consumeForSingleTransmission(),
        lengths: .notListed(numbering: .citizen)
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
  internal func unblockAgainstABlockedPukThrowsBlocked() throws {
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.unblockCitizenPin1(new: .changedPin1), .status(.authenticationBlocked))
      ])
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
        lengths: .notListed(numbering: .citizen)
      )
      Issue.record("expected pinBlocked")
    } catch let error as CardOperationError {
      #expect(error == .pinBlocked)
    } catch {
      Issue.record("unexpected error type")
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func unblockAgainstAnInvalidatedSlotThrowsInvalidated() throws {
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.unblockCitizenPin1(new: .changedPin1), .status(.referenceDataInvalidated))
      ])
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
        lengths: .notListed(numbering: .citizen)
      )
      Issue.record("expected credentialInvalidated")
    } catch let error as CardOperationError {
      #expect(error == .credentialInvalidated)
    } catch {
      Issue.record("unexpected error type")
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func changeResidualStatusMapsToUpdateFailed() throws {
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.change(.citizenPin2, current: .sixDigits, new: .changedPin2), .status(.wrongLength))
      ])
    let operations = CardOperations(channel: channel)
    guard
      let current = Pin2(digits: FineidTestVector.Entry.sixDigits.rawValue),
      let new = Pin2(digits: FineidTestVector.Entry.changedPin2.rawValue)
    else {
      Issue.record("valid PIN failed to construct")
      return
    }
    do {
      try operations.changePin2(
        current: current.consumeForSingleTransmission(),
        new: new.consumeForSingleTransmission(),
        lengths: .notListed(numbering: .citizen)
      )
      Issue.record("expected credentialUpdateFailed")
    } catch let error as CardOperationError {
      #expect(error == .credentialUpdateFailed(.wrongLength))
    } catch {
      Issue.record("unexpected error type")
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func verifyPin2MapsInvalidationAfterActivation() throws {
    // The card can invalidate a previously configured slot at VERIFY.
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.verify(.citizenPin2, .sixDigits), .status(.referenceDataInvalidated))
      ])
    let operations = CardOperations(channel: channel)
    guard let pin = Pin2(digits: FineidTestVector.Entry.sixDigits.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    do {
      try operations.verifyPin2(pin.consumeForSingleTransmission())
      Issue.record("expected credentialInvalidated")
    } catch let error as CardOperationError {
      #expect(error == .credentialInvalidated)
    } catch {
      Issue.record("unexpected error type")
    }
    #expect(channel.isExhausted)
  }
}
