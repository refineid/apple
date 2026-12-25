// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Transactional contactless PIN rotation and PUK unblock workflows for
/// FINEID organizational cards (Idemia Cosmo X / FINEID S1 v5.0).
///
/// Mirrors `refineid-card-ops` organizational contactless workflows:
/// - Unblocks establish `PACE(PUK)` and issue a `PaceHandshake`-proved
///   new-only `RESET RETRY COUNTER` (selecting `DF.ESIGN` for PIN 2).
/// - Changes establish `PACE(PIN1)` or `PACE(PIN2)` and issue `PresentAgain`
///   `CHANGE REFERENCE DATA` (re-presenting the current PIN from the same
///   zeroizing custody entry).
/// - Wrong credentials surface as ``Outcome/wrongCredential(remaining:)`` or
///   ``Outcome/locked`` rather than thrown transport errors.
public enum OrganizationPinManagement {
  /// Outcome of one contactless organizational PIN reset or change.
  public enum Outcome: Equatable, Sendable {
    /// Credential counter is exhausted and the card blocked the slot.
    case locked

    /// Local retry floor refused to send a credential command.
    case retryFloorRefused(RetryFloorVerdict, RetryProbeOutcome)

    /// PIN was updated on the card.
    case success

    /// Presented PUK or current PIN was wrong; `remaining` tries stay.
    case wrongCredential(remaining: RetryCount)
  }

  /// Unblocks PIN 1 on a contactless organizational card via `PACE(PUK)` +
  /// `RESET RETRY COUNTER` (`PaceHandshake` proof).
  public static func unblockPin1(
    over channel: any CardChannel,
    puk: consuming PukTransmission,
    new: consuming Pin1Transmission
  ) throws -> Outcome {
    try? CardOperations(channel: channel).selectMainFile()
    let opened: OrganizationCardOpening.Opened
    do {
      opened = try OrganizationCardOpening.puk(over: channel, puk, target: .recoverPin1)
    } catch let failure as PaceEstablishment.Failure {
      return try mapPaceFailure(failure)
    }
    let lengths = try prepareLengths(over: opened.operations)
    do {
      try opened.operations.resetPin1OnPukChannel(new: new, lengths: lengths)
      return .success
    } catch let error as CardOperationError {
      return try mapUpdateError(error)
    }
  }

  /// Unblocks PIN 2 on a contactless organizational card via `PACE(PUK)` +
  /// `SELECT DF.ESIGN` + `RESET RETRY COUNTER` (`PaceHandshake` proof).
  public static func unblockPin2(
    over channel: any CardChannel,
    puk: consuming PukTransmission,
    new: consuming Pin2Transmission
  ) throws -> Outcome {
    try? CardOperations(channel: channel).selectMainFile()
    let opened: OrganizationCardOpening.Opened
    do {
      opened = try OrganizationCardOpening.puk(over: channel, puk, target: .recoverPin2)
    } catch let failure as PaceEstablishment.Failure {
      return try mapPaceFailure(failure)
    }
    let lengths = try prepareLengths(over: opened.operations)
    do {
      try opened.operations.resetPin2OnPukChannel(new: new, lengths: lengths)
      return .success
    } catch let error as CardOperationError {
      return try mapUpdateError(error)
    }
  }

  /// Changes PIN 1 on a contactless organizational card via `PACE(PIN1)` +
  /// `CHANGE REFERENCE DATA` (`PresentAgain` proof from `current`).
  public static func changePin1(
    over channel: any CardChannel,
    current: Pin1Entry,
    new: consuming Pin1Transmission
  ) throws -> Outcome {
    try? CardOperations(channel: channel).selectMainFile()
    let opened: OrganizationCardOpening.Opened
    do {
      opened = try OrganizationCardOpening.pin1(
        over: channel,
        current.issue().consumeForSingleTransmission(),
        spending: .entered
      )
    } catch let failure as PaceEstablishment.Failure {
      return try mapPaceFailure(failure)
    }
    let lengths = try prepareLengths(over: opened.operations)
    do {
      try opened.operations.changePin1(
        current: current.issue().consumeForSingleTransmission(),
        new: new,
        lengths: lengths
      )
      return .success
    } catch let error as CardOperationError {
      return try mapUpdateError(error)
    }
  }

  /// Changes PIN 2 on a contactless organizational card via `PACE(PIN2)` +
  /// `SELECT DF.ESIGN` + `CHANGE REFERENCE DATA` (`PresentAgain` proof).
  public static func changePin2(
    over channel: any CardChannel,
    current: Pin2Entry,
    new: consuming Pin2Transmission
  ) throws -> Outcome {
    try? CardOperations(channel: channel).selectMainFile()
    let opened: OrganizationCardOpening.Opened
    do {
      opened = try OrganizationCardOpening.pin2(
        over: channel,
        current.issue().consumeForSingleTransmission()
      )
    } catch let failure as PaceEstablishment.Failure {
      return try mapPaceFailure(failure)
    }
    let lengths = try prepareLengths(over: opened.operations)
    do {
      try opened.operations.changePin2(
        current: current.issue().consumeForSingleTransmission(),
        new: new,
        lengths: lengths
      )
      return .success
    } catch let error as CardOperationError {
      return try mapUpdateError(error)
    }
  }

  private static func prepareLengths(over operations: CardOperations) throws -> CardPinLengths {
    try operations.selectCardApplication()
    return try operations.readCardPinLengths()
  }

  private static func mapPaceFailure(_ failure: PaceEstablishment.Failure) throws -> Outcome {
    switch failure {
    case .credentialBlocked:
      return .locked

    case .wrongPin(let remaining):
      return remaining.isBlocked ? .locked : .wrongCredential(remaining: remaining)

    case .retryFloorRefused(let verdict, let state):
      return .retryFloorRefused(verdict, state)

    default:
      throw failure
    }
  }

  private static func mapUpdateError(_ error: CardOperationError) throws -> Outcome {
    switch error {
    case .pinRejected(let remaining):
      return remaining.isBlocked ? .locked : .wrongCredential(remaining: remaining)

    case .pinBlocked:
      return .locked

    default:
      throw error
    }
  }
}
