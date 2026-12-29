// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Opens an organization card on an antenna with the PIN an operation
/// spends.
///
/// PACE runs with PIN 1 or PIN 2 as its password (FINEID S1 v4.0,
/// organizational cards, section 2.1). The retry floor decides on the
/// state MSE:Set AT reports, before the first GENERAL AUTHENTICATE, where
/// the card takes a try that it returns only when the handshake completes.
/// A completed PACE counts as that PIN verified, so nothing here sends a
/// VERIFY, and the card refuses a VERIFY status probe inside the channel.
///
/// Every failure is the ``PaceEstablishment/Failure`` the handshake
/// threw, or the card's refusal of the application select after it.
public enum OrganizationCardOpening {
  /// What an opened channel carries.
  public struct Opened {
    /// The operations over the secure channel, marked with the PIN that
    /// opened it.
    public let operations: CardOperations

    /// The PIN's state as MSE:Set AT reported it.
    public let pinState: RetryProbeOutcome
  }

  /// PACE with PIN 1, then the FINEID application selected in the channel,
  /// where the authentication key signs.
  ///
  /// The optional check runs after retry admission and before the first
  /// GENERAL AUTHENTICATE. Throwing here spends no PIN attempt.
  public static func pin1(
    over channel: any CardChannel,
    _ pin: consuming Pin1Transmission,
    spending: PinAdmission.Spending,
    onPinState: ((RetryProbeOutcome) throws -> Void)? = nil
  ) throws -> Opened {
    let opened = try Self.opened(
      over: channel,
      password: PacePassword(pin1: pin, spending: spending),
      role: .pin1, reset: nil, onPinState: onPinState)
    try opened.operations.selectCardApplication()
    return opened
  }

  /// PACE with PIN 2; the card stays at the main file, from which the
  /// operation selects DF.ESIGN (FINEID S4-2 v4.0 section 4.6.21).
  public static func pin2(
    over channel: any CardChannel,
    _ pin: consuming Pin2Transmission
  ) throws -> Opened {
    try Self.opened(
      over: channel, password: PacePassword(pin2: pin), role: .pin2, reset: nil, onPinState: nil)
  }

  /// PACE with the PUK; the card stays at the main file.
  ///
  /// A PIN is reset on this channel with the handshake as the proof, and
  /// the PUK is not sent again (FINEID S4-2 v4.0 section 4.3; BSI TR-03110-3
  /// section B.7.1).
  public static func puk(
    over channel: any CardChannel,
    _ puk: consuming PukTransmission,
    target: OrganizationReset
  ) throws -> Opened {
    try CardOperations(channel: channel).checkOrganizationReset(target)
    return try Self.opened(
      over: channel, password: PacePassword(puk: puk), role: .puk, reset: target, onPinState: nil)
  }

  internal static func opened(
    over channel: any CardChannel,
    password: consuming PacePassword,
    role: CredentialRole,
    reset: OrganizationReset?,
    onPinState: ((RetryProbeOutcome) throws -> Void)?
  ) throws -> Opened {
    var handshake = PaceEstablishment(channel: channel)
    handshake.beforePin1 = onPinState
    let established = try handshake.establish(with: password)
    guard let pinState = established.pinState else {
      throw PaceEstablishment.Failure.malformedResponse
    }
    let secure = SecureMessagingChannel(wrapping: channel, sessionKeys: established.keys)
    let operations = CardOperations(
      channel: secure, openedWith: role, plainChannel: channel, reset: reset)
    // Keep both issuance probes for publication on this PIN 1 channel.
    // VERIFY status is unavailable once the handshake completes.
    if role == .pin1, let companion = established.companionState {
      operations.referenceMemo.probedRetryCounters[.pin1] = pinState
      operations.referenceMemo.probedRetryCounters[.pin2] = companion
    }
    return Opened(operations: operations, pinState: pinState)
  }
}
