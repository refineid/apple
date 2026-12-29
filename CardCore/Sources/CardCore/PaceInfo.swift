// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// One PACE suite a card publishes: `id-PACE-ECDH-GM-AES-CBC-CMAC-256` or
/// `id-PACE-ECDH-IM-AES-CBC-CMAC-256`, `PACEInfo` version 2, over a
/// standardized domain parameter from ``PaceDomain``.
///
/// CardAccess.parse(_:) and CardAccess.init(file:) report the suites
/// in a supplied file. No unprotected advertisement authenticates a card.
public struct PaceInfo: Equatable, Sendable {
  /// The mapping the suite names.
  public let mapping: PaceMapping

  /// The domain parameter the suite names.
  public let domain: PaceDomain

  /// Human-readable name of the suite selected from this card.
  public var summary: String {
    mechanism.name + " (" + domain.parameter.name + ")"
  }

  /// The mechanism used in both MSE:Set AT and the authentication token.
  internal var mechanism: CardAccessValues.Mechanism {
    CardAccessValues.Mechanism(mapping)
  }

  internal init(mapping: PaceMapping, domain: PaceDomain) {
    self.mapping = mapping
    self.domain = domain
  }
}
