// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// EF.CardAccess: the PACE suites a card publishes before any channel
/// exists (BSI TR-03110-3 sections A.1 and A.1.2.1, table 2).
///
/// The file is unprotected, and domain parameters a terminal has not
/// verified can leak the password (section A.2.1.3), so only the
/// standardized domain parameters of ``PaceDomain`` are admitted. Other
/// entries -- other protocols, chip-authentication mapping, other ciphers,
/// other versions, explicit domain parameters -- are not kept; a malformed
/// entry of a suite this build runs fails the parse.
///
/// The citizen cards publish generic and chip-authentication mapping over
/// brainpoolP384r1 (FINEID S4-1 v4.2 section 3.2); the organization cards
/// publish generic and integrated mapping over NIST P-256 and P-384
/// (FINEID S4-2 v4.0 section 6).
public struct CardAccess: Equatable, Sendable {
  /// Why EF.CardAccess did not parse.
  public enum Failure: Error, Equatable, Sendable {
    /// A `PACEInfo` of a suite this build runs does not have the version
    /// and optional parameter identifier, as minimal DER INTEGERs, and
    /// nothing else (BSI TR-03110-3 appendix A.1.1.1).
    case malformedPaceInfo

    /// An element of the set is not a `SEQUENCE` that starts with its
    /// protocol object identifier.
    case malformedSecurityInfo

    /// The file is not one DER `SET OF SecurityInfo` and nothing else.
    case notSecurityInfos
  }

  /// The parsed suites, in the order the card lists them.
  public let suites: [PaceInfo]

  /// The generic-mapping suite the handshake runs.
  ///
  /// The listed one over the most preferred domain parameter; nil when the
  /// card lists none.
  public var genericMappingSuite: PaceInfo? {
    for domain in PaceDomain.preference {
      if let suite = suites.first(where: { $0.mapping == .generic && $0.domain == domain }) {
        return suite
      }
    }
    return nil
  }

  /// Use the same observation for reporting and selecting a suite.
  public init(file: CardAccessFile) throws(Failure) {
    if let failure = file.failure { throw failure }
    suites = file.entries.compactMap(\.suite)
  }

  /// Parses EF.CardAccess as read from the card.
  public static func parse(_ der: Data) throws(Failure) -> Self {
    try Self(file: CardAccessFile(der: der))
  }
}
