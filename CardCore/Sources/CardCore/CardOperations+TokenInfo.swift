// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Token-info and credential-attribute read helpers split from `CardOperations.swift`.
extension CardOperations {
  internal enum SerialRead {
    case citizenSetup
    case wholeObject
  }

  /// Reads one credential's usage allowances, counter-safe.
  ///
  /// The same GET DATA container the retry probe uses, read for the
  /// other numbers in it: whether the card limits how many times this
  /// credential may be used, and - for the PUK - how many unblocks it
  /// has left.
  public func readAllowances(role: CredentialRole) throws -> CredentialAllowances? {
    let references = (try? resolveCredentialReferences()) ?? .citizen
    guard references != .estonian2018 else { return nil }
    let response = try transmit(.readCredentialAttributes(role: role, references: references))
    guard response.statusWord == .success else { return nil }
    return CredentialAttributes.allowances(fromResponseBody: response.payload)
  }

  /// Reads a PIN's changed-since-manufacture record, counter-safe
  /// (the GET DATA PIN-container form, S1 v4.2 section 3.15.3; GED24035
  /// section 8.3.4).
  ///
  /// The record decides whether a PIN awaits activation under both
  /// S4-1 section 4.6 schemes. Any refusal answers `unreadable` rather than
  /// throwing: no decision may turn an unreadable record into permission.
  public func readPinChangeRecord(role: CredentialRole) throws -> PinChangeRecord {
    guard referenceMemo.resolved != .estonian2018 else { return .unreadable }
    return try pinChangeProbe(role: role).record
  }

  /// Preserve the status for callers that must stop on a channel refusal.
  internal func pinChangeProbe(
    role: CredentialRole
  ) throws -> (record: PinChangeRecord, status: StatusWord) {
    let references = referenceMemo.resolved ?? .citizen
    let response = try transmit(.readCredentialAttributes(role: role, references: references))
    guard response.statusWord == .success else {
      return (.unreadable, response.statusWord)
    }
    return (CredentialAttributes.pinChangeRecord(fromResponseBody: response.payload), .success)
  }

  /// Whether the card enforces changing its initial PIN 2 before the signature
  /// key can be used and PIN 2 is still unchanged (EstEID 2025, GED24035
  /// sections 3.1, 7.8.1, and 8.3.4).
  public func requiresPin2ChangeBeforeSigning() throws -> Bool {
    guard (try resolveCredentialReferences()) == .estonian2025 else {
      return false
    }
    return (try readPinChangeRecord(role: .pin2)) == .unchanged
  }

  /// What `EF.TokenInfo` says the card is, for the status screen.
  ///
  /// Best effort by nature: the fields are optional in PKCS#15, so a
  /// card that says nothing about itself is normal and answers nil.
  public func readTokenDescription() throws -> String? {
    if referenceMemo.resolved == .estonian2018 {
      return "Estonian eID"
    }
    let selected = try transmit(.selectElementaryFile(.tokenInfo))
    guard selected.statusWord == .success else {
      throw CardOperationError.selectRejected(selected.statusWord)
    }
    var assembler = BinaryReadAssembler(
      mode: .singleDerObject,
      chunkLength: channel.readChunkLength
    )
    return TokenInfoFile.description(fromContent: try drive(&assembler))
  }

  /// Reads the card's full hardware serial for card-bound security bindings.
  ///
  /// FINEID and EstEID 2025 supply it from `EF.TokenInfo` (`5032`); EstEID 2018
  /// has no serialNumber in CIAInfo and uses its validated `EF.D003` document
  /// number instead.
  public func readChipSerial() throws -> ChipSerial {
    if referenceMemo.resolved == .estonian2018 {
      let documentNumber = try readEstonian2018DocumentNumber()
      return ChipSerial(documentNumber: documentNumber)
    }
    do {
      return try readTokenInfoChipSerial(for: .wholeObject)
    } catch CardOperationError.selectRejected(.fileNotFound)
      where referenceMemo.resolved == .estonian2025
    {
      try selectCardApplication()
      return try readTokenInfoChipSerial(for: .wholeObject)
    }
  }

  internal func readTokenInfoChipSerial(for purpose: SerialRead) throws -> ChipSerial {
    referenceMemo.observedSerial = nil
    let selected = try transmit(.selectElementaryFile(.tokenInfo))
    guard selected.statusWord == .success else {
      throw CardOperationError.selectRejected(selected.statusWord)
    }
    var assembler = BinaryReadAssembler(
      mode: purpose == .citizenSetup ? .registrationSerial : .singleDerObject,
      chunkLength: channel.readChunkLength
    )
    let content = try drive(&assembler)
    if purpose == .citizenSetup {
      // Only a complete field in the first window can bind a future tap.
      // For a longer layout require the same strict field checks AND a
      // complete object. A bad version cannot pass via the full parser.
      guard let field = TokenInfoFile.serialField(in: content), let chip = field.chip else {
        throw CardOperationError.tokenInfoMalformed
      }
      if content.count <= TokenInfoFile.serialWindow {
        referenceMemo.observedSerial = field
      } else if TokenInfoFile.serial(fromContent: content) != chip {
        throw CardOperationError.tokenInfoMalformed
      }
      return chip
    }
    guard let serial = TokenInfoFile.serial(fromContent: content) else {
      throw CardOperationError.tokenInfoMalformed
    }
    if resolvedNumbering == .citizen, content.count >= TokenInfoFile.serialWindow {
      let field = TokenInfoFile.serialField(in: content.prefix(TokenInfoFile.serialWindow))
      if field?.chip == serial { referenceMemo.observedSerial = field }
    }
    return serial
  }
}
