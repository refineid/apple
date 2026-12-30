// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// The CAN accepted by one identified personal chip.
///
/// Only a CAN PACE session can produce this value. Organization PACE uses PIN types.
public struct PersonalCardAccessNumber: Sendable, CustomReflectable {
  /// One exclusive setup or reader session.
  ///
  /// The PACE input and card observations cannot be supplied by separate callers.
  public struct Session: CustomReflectable {
    /// Keeps the secure session and input out of diagnostics.
    public var customMirror: Mirror { Mirror(self, children: []) }

    /// The operations on this exact secure channel.
    public let operations: CardOperations
    private let number: CardAccessNumber
    private var candidate: PrimeStore.Registration?

    /// Available only after the session has read the card identity.
    public var verifiedNumber: PersonalCardAccessNumber? {
      guard
        PersonalCardAccessNumber.permits(
          numbering: operations.resolvedNumbering,
          probe: operations.probedRetryCounter(role: .pin1)),
        let observed = operations.referenceMemo.observedChip
      else { return nil }
      var verified = PersonalCardAccessNumber(number: number, chip: observed)
      if operations.referenceMemo.activatedNumbering == .citizen,
        let field = operations.referenceMemo.observedSerial, field.chip == observed,
        let leaf = operations.referenceMemo.certificates[.authentication]
      {
        verified.registration = (field, leaf)
      }
      return verified
    }

    /// Establishes CAN PACE without assuming the holder selected the right kind.
    public init(
      over channel: any CardChannel, accessNumber: CardAccessNumber, prefersEstonian2018: Bool
    ) throws {
      operations = try CardOperations.openCanSecureChannel(
        over: channel, accessNumber: accessNumber, prefersEstonian2018: prefersEstonian2018,
        diagnostic: nil
      ).operations
      number = accessNumber
    }

    /// The registered iPhone path has already classified a Finnish personal card.
    public init(
      over channel: any CardChannel,
      accessNumber: CardAccessNumber,
      antennaSetup lookup: PrimeLookupIdentifier
    ) throws {
      number = accessNumber
      if let selected = PrimeStore.registration, selected.generation != nil,
        selected.numbering == .citizen, selected.loginSerial != nil,
        let match = PrimeStore.selectedContactless(lookupID: lookup),
        match.isRegistrationField, match.identity.can == accessNumber.storageValue,
        match.identity.certDER == selected.certificate,
        match.identity.loginSerial == selected.loginSerial, selected.isCurrent
      {
        candidate = selected
      }
      operations = try CardOperations.openStandardCanSecureChannel(
        over: channel, accessNumber: accessNumber, directCardAccess: candidate != nil,
        diagnostic: nil
      ).operations
    }

    /// Read TokenInfo before opening the certificate file.
    ///
    /// Only a selected registration for this lookup, CAN and exact chip can be reused.
    /// A different card continues with its own live certificate.
    public func beginCitizenSetup(
      canReuse: (PrimeStore.Registration) -> Bool
    ) throws -> PrimeStore.Registration? {
      let eligible = candidate.flatMap { canReuse($0) ? $0 : nil }
      let field = try operations.startCitizenSetup(matching: eligible?.loginSerial)
      guard let selected = eligible, let field, selected.loginSerial == field else { return nil }
      guard selected.isCurrent else { throw CardOperationError.tokenInfoMalformed }
      return selected
    }
  }

  internal let number: CardAccessNumber
  internal let chip: ChipSerial
  /// Same-channel evidence only, never populated by the requester.
  internal private(set) var registration: (serial: TokenInfoFile.SerialField, certificate: Data)?

  /// Never expose either the credential or the chip identifier to reflection.
  public var customMirror: Mirror { Mirror(self, children: []) }

  fileprivate init(number: CardAccessNumber, chip: ChipSerial) {
    self.number = number
    self.chip = chip
  }

  /// Opaque Keychain coordinates use the full security identity.
  internal static func account(for chip: ChipSerial) -> String {
    Data(SHA256.hash(data: Data(chip.value.utf8))).base64EncodedString()
  }

  /// An unresolved citizen fallback cannot prove the card kind.
  internal static func permits(
    numbering: CredentialReferenceSet?, probe: RetryProbeOutcome?
  ) -> Bool {
    switch numbering {
    case .organization, nil:
      false
    case .estonian2018:
      true
    case .citizen, .estonian2025:
      switch probe {
      case .remaining, .verified, .locked, .invalidated:
        true
      case .noInformation, .other, nil:
        false
      }
    }
  }
}
