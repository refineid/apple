// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Session-scoped memory of the credential reference numbering the card
/// answered to, so one resolution serves every later command.
///
/// A reference type on purpose: `CardOperations` is a value that may be
/// handed around within one exclusive session, and the numbering is a
/// property of the card behind the session, not of any one copy of the
/// operations value. The memo is written by whichever operation resolves
/// first and read by everything after it - including the signing chain,
/// which must pick the organization form without adding a probe of its
/// own.
internal final class CredentialReferenceMemo: ~Sendable {
  /// The numbering the card confirmed, or nil before the first probe.
  internal var resolved: CredentialReferenceSet?

  /// One early TokenInfo observation, consumed only by personal setup.
  internal var setupChip: ChipSerial?
  internal var setupChanges: [CredentialRole: PinChangeRecord] = [:]

  /// Full security identity read from this channel, never supplied by a caller.
  internal var observedChip: ChipSerial?
  /// Original octets observed in the bounded window of the complete file.
  internal var observedSerial: TokenInfoFile.SerialField?

  /// Probed retry counter outcomes per role, cached for the lifetime of this session.
  internal var probedRetryCounters: [CredentialRole: RetryProbeOutcome] = [:]

  /// Profile for which both FINEID activation checks passed in this session.
  internal var activatedNumbering: CredentialReferenceSet?

  /// A later publication check supersedes the initial PACE observations.
  internal var checkedPublication = false

  /// Each target is authorized once, even across copies of these operations.
  internal var spentResetTargets: Set<CredentialRole> = []

  /// The PACE suite password states are read under, once per session.
  internal var passwordStateSuite: PaceInfo?

  /// The IAS-ECC root AID that answered on an EstEID 2018 card (Cosmo v8 or Cosmo X).
  internal var estonian2018Aid: ApplicationIdentifier?

  /// Immutable certificate bytes observed on this exact protected channel.
  internal var certificates: [CertificateSlot: Data] = [:]

  /// Live PKCS#15 certificate paths discovered from EF.OD / EF.CD / EF.PrKD, once per session.
  internal var discoveredCertificatePaths: [CertificateSlot: [FileIdentifier]] = [:]

  /// Live PKCS#15 key references discovered from EF.PrKD, once per session.
  internal var discoveredKeyReferences: [CardSigningKey: UInt8] = [:]

  /// Whether all directories named by EF.OD have been read in this session.
  internal var completedDirectoryDiscovery = false

  /// The EF.AOD file identifier discovered from EF.OD, when present.
  internal var discoveredAodFile: FileIdentifier?
}
