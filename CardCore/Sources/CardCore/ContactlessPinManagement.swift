// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Transactional contactless CAN-PACE PIN unblock and change workflows for
/// FINEID citizen cards (`Gemalto S4-1 v3.1`, `Thales S4-1 v4.0`) and
/// `EstEID 2025` cards, mirroring `refineid-card-ops` contactless workflows.
///
/// Every entry point enforces the card's PIN-length bounds and ``RetryFloor``
/// on the presented credential before sending any credential-bearing APDU,
/// and invokes `onExit` unconditionally so desktop PC/SC sessions reset the
/// card on exit.
public enum ContactlessPinManagement {
  /// Outcome of one contactless CAN-PACE PIN unblock or change.
  public enum Outcome: Equatable, Sendable {
    /// PACE rejected the Card Access Number.
    case accessNumberRejected

    /// Credential slot is invalidated (`6984`).
    case credentialInvalidated

    /// Presented credential is blocked (`6983` or zero attempts left).
    case locked

    /// Entered credential length was outside the card's accepted bounds.
    case pinLengthRefused(CredentialRole)

    /// Local retry floor refused to spend a try.
    case retryFloorRefused(RetryFloorVerdict, RetryProbeOutcome)

    /// PIN was updated on the card.
    case success

    /// Presented PUK or current PIN was rejected; `remaining` tries stay.
    case wrongCredential(remaining: RetryCount)
  }

  /// Report returned by a transactional contactless PIN operation.
  public struct Report: Equatable, Sendable {
    /// Printed card serial when readable, else empty.
    public let cardSerial: String

    /// Credential reference numbering resolved inside secure messaging.
    public let numbering: CredentialReferenceSet?

    /// Typed outcome of the operation.
    public let outcome: Outcome
  }

  private struct OpenedSession {
    let operations: CardOperations
    let cardSerial: String
    let lengths: CardPinLengths
  }

  /// Unblocks PIN 1 using `puk` over a CAN-opened PACE channel.
  public static func unblockPin1(
    over channel: any CardChannel,
    accessNumber: CardAccessNumber,
    puk: consuming PukTransmission,
    new: consuming Pin1Transmission,
    prefersEstonian2018: Bool = false,
    onExit: (() -> Void)? = nil
  ) throws -> Report {
    defer { onExit?() }
    let session = try openSession(
      over: channel,
      accessNumber: accessNumber,
      prefersEstonian2018: prefersEstonian2018
    )
    guard let session else {
      return Report(cardSerial: "", numbering: nil, outcome: .accessNumberRejected)
    }
    if let refusal = checkFloor(role: .puk, on: session.operations) {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: refusal
      )
    }
    do {
      try session.operations.unblockPin1(puk: puk, new: new, lengths: session.lengths)
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: .success
      )
    } catch let error as CardOperationError {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: try mapUpdateError(error)
      )
    }
  }

  /// Unblocks PIN 2 using `puk` over a CAN-opened PACE channel.
  public static func unblockPin2(
    over channel: any CardChannel,
    accessNumber: CardAccessNumber,
    puk: consuming PukTransmission,
    new: consuming Pin2Transmission,
    prefersEstonian2018: Bool = false,
    onExit: (() -> Void)? = nil
  ) throws -> Report {
    defer { onExit?() }
    let session = try openSession(
      over: channel,
      accessNumber: accessNumber,
      prefersEstonian2018: prefersEstonian2018
    )
    guard let session else {
      return Report(cardSerial: "", numbering: nil, outcome: .accessNumberRejected)
    }
    if let refusal = checkFloor(role: .puk, on: session.operations) {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: refusal
      )
    }
    do {
      try session.operations.unblockPin2(puk: puk, new: new, lengths: session.lengths)
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: .success
      )
    } catch let error as CardOperationError {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: try mapUpdateError(error)
      )
    }
  }

  /// Rotates PIN 1 over a CAN-opened PACE channel.
  public static func changePin1(
    over channel: any CardChannel,
    accessNumber: CardAccessNumber,
    current: consuming Pin1Transmission,
    new: consuming Pin1Transmission,
    prefersEstonian2018: Bool = false,
    onExit: (() -> Void)? = nil
  ) throws -> Report {
    defer { onExit?() }
    let session = try openSession(
      over: channel,
      accessNumber: accessNumber,
      prefersEstonian2018: prefersEstonian2018
    )
    guard let session else {
      return Report(cardSerial: "", numbering: nil, outcome: .accessNumberRejected)
    }
    if let refusal = checkFloor(role: .pin1, on: session.operations) {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: refusal
      )
    }
    do {
      try session.operations.changePin1(current: current, new: new, lengths: session.lengths)
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: .success
      )
    } catch let error as CardOperationError {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: try mapUpdateError(error)
      )
    }
  }

  /// Rotates PIN 2 over a CAN-opened PACE channel.
  public static func changePin2(
    over channel: any CardChannel,
    accessNumber: CardAccessNumber,
    current: consuming Pin2Transmission,
    new: consuming Pin2Transmission,
    prefersEstonian2018: Bool = false,
    onExit: (() -> Void)? = nil
  ) throws -> Report {
    defer { onExit?() }
    let session = try openSession(
      over: channel,
      accessNumber: accessNumber,
      prefersEstonian2018: prefersEstonian2018
    )
    guard let session else {
      return Report(cardSerial: "", numbering: nil, outcome: .accessNumberRejected)
    }
    if let refusal = checkFloor(role: .pin2, on: session.operations) {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: refusal
      )
    }
    do {
      try session.operations.changePin2(current: current, new: new, lengths: session.lengths)
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: .success
      )
    } catch let error as CardOperationError {
      return Report(
        cardSerial: session.cardSerial,
        numbering: session.lengths.numbering,
        outcome: try mapUpdateError(error)
      )
    }
  }

  private static func openSession(
    over channel: any CardChannel,
    accessNumber: CardAccessNumber,
    prefersEstonian2018: Bool
  ) throws -> OpenedSession? {
    if !prefersEstonian2018 {
      try? CardOperations(channel: channel).selectMainFile()
    }
    let operations: CardOperations
    do {
      (_, operations) = try CardOperations.openCanSecureChannel(
        over: channel,
        accessNumber: accessNumber,
        prefersEstonian2018: prefersEstonian2018,
        diagnostic: nil
      )
    } catch PaceEstablishment.Failure.authenticationTokenMismatch,
      PaceEstablishment.Failure.cardRejected(.authenticationFailed)
    {
      return nil
    }
    let serial = (try? operations.readCardIdentitySerials().printedSerial.value) ?? ""
    try operations.selectCardApplication()
    _ = try operations.resolveCredentialReferences()
    let lengths = try operations.readCardPinLengths()
    return OpenedSession(operations: operations, cardSerial: serial, lengths: lengths)
  }

  private static func checkFloor(role: CredentialRole, on operations: CardOperations) -> Outcome? {
    guard let probe = try? operations.probeRetryCounter(role: role) else {
      return .retryFloorRefused(.refuseUnreadable, .noInformation)
    }
    let verdict = RetryFloor.evaluate(
      probeOutcome: probe,
      presenting: role,
      maximumAttempts: operations.pristineRetryAllowance
    )
    return verdict == .proceed ? nil : .retryFloorRefused(verdict, probe)
  }

  private static func mapUpdateError(_ error: CardOperationError) throws -> Outcome {
    switch error {
    case .pinRejected(let remaining):
      return remaining.isBlocked ? .locked : .wrongCredential(remaining: remaining)

    case .pinBlocked:
      return .locked

    case .credentialInvalidated:
      return .credentialInvalidated

    case .pinLengthRefused(let role):
      return .pinLengthRefused(role)

    default:
      throw error
    }
  }
}
