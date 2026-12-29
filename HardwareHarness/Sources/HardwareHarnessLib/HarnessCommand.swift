// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Parsed CLI command for `refineid-hw`.
public enum HarnessCommand: Equatable, Sendable {
  /// Reads and summarizes all present certificates without PII.
  case certs(interface: HarnessInterface, slotFilter: String?, credentials: HarnessCredentialSet)

  /// Changes PIN 1 or PIN 2 (self-restoring `original -> alternate -> original`).
  case change(PinActionOptions)

  /// Reads the eMRTD application over CAN-PACE (`DG1/DG2/DG7/SOD/DG14 CA/DG15 AA`).
  case emrtd(interface: HarnessInterface, slotFilter: String?, credentials: HarnessCredentialSet)

  /// Displays CLI usage text.
  case help

  /// Inspects a card over contact or NFC.
  case inspect(interface: HarnessInterface, slotFilter: String?, credentials: HarnessCredentialSet)

  /// Requests a client-certificate challenge at explicitly selected HTTPS sites.
  case login(HarnessLogin)

  /// Executes the full parity test matrix for one card profile and interface.
  case matrix(MatrixOptions)

  /// Lists all attached smart-card slots with mute-card and card-model diagnosis.
  case readers

  /// Unblocks PIN 1 or PIN 2 using PUK.
  case unblock(PinActionOptions)

  /// Verifies PIN 1 or PIN 2.
  case verify(
    role: CredentialRole,
    interface: HarnessInterface,
    slotFilter: String?,
    credentials: HarnessCredentialSet
  )

  /// Options shared by standalone PIN unblock and change commands.
  public struct PinActionOptions: Equatable, Sendable {
    /// Target PIN role (`.pin1` or `.pin2`).
    public let role: CredentialRole

    /// Physical transport interface.
    public let interface: HarnessInterface

    /// Optional case-insensitive reader slot name filter.
    public let slotFilter: String?

    /// Credential file paths.
    public let credentials: HarnessCredentialSet

    /// Whether to use organizational contactless PACE(PUK)/PACE(PIN) flows.
    public let organization: Bool

    /// Creates standalone PIN action options.
    public init(
      role: CredentialRole,
      interface: HarnessInterface,
      slotFilter: String?,
      credentials: HarnessCredentialSet,
      organization: Bool
    ) {
      self.role = role
      self.interface = interface
      self.slotFilter = slotFilter
      self.credentials = credentials
      self.organization = organization
    }
  }

  /// Options for running one card profile in the hardware matrix.
  public struct MatrixOptions: Equatable, Sendable {
    /// Target card profile preset.
    public let profile: HarnessCardProfile

    /// Physical transport interface.
    public let interface: HarnessInterface

    /// Optional case-insensitive reader slot name filter.
    public let slotFilter: String?

    /// Resolved credential file paths.
    public let credentials: HarnessCredentialSet

    /// Whether self-restoring destructive steps (PUK unblock / PIN rotation) run.
    public let allowDestructive: Bool

    /// Creates matrix execution options.
    public init(
      profile: HarnessCardProfile,
      interface: HarnessInterface,
      slotFilter: String?,
      credentials: HarnessCredentialSet,
      allowDestructive: Bool
    ) {
      self.profile = profile
      self.interface = interface
      self.slotFilter = slotFilter
      self.credentials = credentials
      self.allowDestructive = allowDestructive
    }
  }

  /// Concise usage help text.
  public static let usageText = """
    Usage: refineid-hw <subcommand> [options]

    Subcommands:
      readers                                  List slots, mute diagnosis, and card models
      inspect  [--interface contact|nfc]       Inspect card state (counters, EF.DIR, EF.5007)
      login    --site <card|suomi|all|https-url> [--verbose]
                                               Probe the selected HTTPS site with one published identity
      certs    [--interface contact|nfc]       Read certificate slots (byte counts & key types only)
      emrtd    --can-file <path>               Read eMRTD (DG1/DG2/DG7/SOD/DG14 CA/DG15 AA)
      unblock  [--role pin1|pin2] [...]        Unblock PIN via PUK (contact, CAN-NFC, or --org)
      change   [--role pin1|pin2] [...]        Self-restoring PIN change (orig -> temp -> orig)
      verify   [--role pin1|pin2] [...]        Verify PIN (contact or CAN-NFC)
      matrix   --card <profile> --interface <contact|nfc> [--creds-dir <dir>] [--allow-destructive]

    Card profiles:
      gemalto-s4-1-v3.1 | thales-s4-1-v4.0 | esteid-2025 | idemia-cosmo-x

    Common options:
      --interface contact|nfc    Target physical interface (default: contact)
      --slot <substring>         Filter reader slot name (case-insensitive)
      --can-file <path>          File containing 6-digit CAN
      --pin1-file <path>         File containing PIN 1
      --pin2-file <path>         File containing PIN 2
      --puk-file <path>          File containing PUK
      --creds-dir <dir>          Resolve <prefix>-{can,pin1,pin2,puk}.txt inside directory
      --role pin1|pin2           Target PIN role (default: pin1)
      --org                      Use organizational PACE(PUK)/PACE(PIN) contactless flow
      --allow-destructive        Enable self-restoring PUK unblock / PIN change matrix steps
    """
}
