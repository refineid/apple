// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Contactless PACE(CAN) card inspection for FINEID citizen cards and EstEID
/// cards, mirroring `refineid-card-ops` `inspect_contactless`.
///
/// Opens CAN-PACE, reads identity serials, resolves credential numbering, and
/// probes side-effect-free PIN 1, PIN 2, and citizen/EstEID PUK status inside
/// secure messaging.
public enum ContactlessInspection {
  /// Side-effect-free inspection snapshot collected inside CAN-PACE secure messaging.
  public struct Snapshot: Equatable, Sendable {
    /// Chip hardware serial, when `EF.TokenInfo` was readable.
    public let chipSerial: String?

    /// Credential reference numbering resolved in this session.
    public let numbering: CredentialReferenceSet

    /// Side-effect-free PIN 1 retry counter probe.
    public let pin1: RetryProbeOutcome

    /// Side-effect-free PIN 2 retry counter probe.
    public let pin2: RetryProbeOutcome

    /// EstEID 2025 PIN 2 unchanged flag (`DF 2F == 00`), false on FINEID cards.
    public let pin2RequiresChange: Bool

    /// Printed card/document serial, when readable.
    public let printedSerial: String?

    /// Side-effect-free PUK retry counter probe (probed on FINEID citizen and
    /// Estonian eID cards; nil on organizational cards inside CAN-PACE).
    public let puk: RetryProbeOutcome?
  }

  /// Failure when opening or inspecting a contactless card with CAN.
  public enum Failure: Error, Equatable, Sendable {
    /// Card rejected the Card Access Number (`6300` or token mismatch).
    case accessNumberRejected
  }

  /// Inspects a contactless card over `channel` using `accessNumber`.
  ///
  /// Always invokes `onExit` on return (both success and error) so desktop
  /// PC/SC callers can reset the card (`SCARD_RESET_CARD`).
  public static func inspect(
    over channel: any CardChannel,
    accessNumber: CardAccessNumber,
    prefersEstonian2018: Bool = false,
    onExit: (() -> Void)? = nil
  ) throws -> Snapshot {
    defer { onExit?() }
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
      throw Failure.accessNumberRejected
    }
    let serials = try? operations.readCardIdentitySerials()
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    let pin1 = try operations.probeRetryCounter(role: .pin1)
    let pin2 = try operations.probeRetryCounter(role: .pin2)
    let puk: RetryProbeOutcome?
    let pin2RequiresChange: Bool
    switch numbering {
    case .citizen, .estonian2018:
      puk = try? operations.probeRetryCounter(role: .puk)
      pin2RequiresChange = false

    case .estonian2025:
      puk = try? operations.probeRetryCounter(role: .puk)
      pin2RequiresChange = (try? operations.readPinChangeRecord(role: .pin2)) == .unchanged

    case .organization:
      puk = nil
      pin2RequiresChange = false
    }
    return Snapshot(
      chipSerial: serials?.chipSerial.value,
      numbering: numbering,
      pin1: pin1,
      pin2: pin2,
      pin2RequiresChange: pin2RequiresChange,
      printedSerial: serials?.printedSerial.value,
      puk: puk
    )
  }

  #if os(macOS)
    /// Inspects a desktop PC/SC contactless card and resets the slot on exit.
    public static func inspect(
      over channel: any CardChannel,
      resettingSlotNamed slotName: String,
      accessNumber: CardAccessNumber,
      prefersEstonian2018: Bool = false
    ) throws -> Snapshot {
      try inspect(
        over: channel,
        accessNumber: accessNumber,
        prefersEstonian2018: prefersEstonian2018,
        onExit: { _ = SlotCardReset.resetCard(slotNamed: slotName) }
      )
    }
  #endif
}
