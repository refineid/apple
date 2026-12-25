// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The only PINs a PUK channel may reset in this session.
public enum OrganizationReset: Equatable, Sendable {
  /// Set the requested factory PINs.
  case activation(CardActivationNeeds)
  /// Recover the basic PIN.
  case recoverPin1
  /// Recover the signature PIN.
  case recoverPin2

  internal func permits(_ role: CredentialRole, purpose: PinUpdatePurpose) -> Bool {
    switch self {
    case .activation(let needs):
      purpose == .activation && ((role == .pin1 && needs.pin1) || (role == .pin2 && needs.pin2))
    case .recoverPin1:
      purpose == .maintenance && role == .pin1
    case .recoverPin2:
      purpose == .maintenance && role == .pin2
    }
  }
}

extension RetryProbeOutcome {
  internal var requiresReset: Bool {
    switch self {
    case .locked, .invalidated:
      true
    case .remaining(let count):
      count.isBlocked
    default:
      false
    }
  }
}

extension CardOperations {
  /// Check the live organization card before using a cached contact identity.
  ///
  /// The returned flag controls whether the optional signing key may be offered.
  public func organizationSigningAvailable() throws -> Bool {
    let first = try readPasswordState(of: .pin1)
    let second = try readPasswordState(of: .pin2)
    try Self.requireIssuedPin(first)
    try Self.requireIssuedPin(second)
    guard PinStatus.isUsable(first, numbering: .organization) else {
      throw ActivationGateError.unconfirmed
    }
    return PinStatus.isUsable(second, numbering: .organization)
  }

  /// Inspect both PINs with MSE before spending a PUK on PACE.
  internal func checkOrganizationReset(_ target: OrganizationReset) throws {
    let first = try readPasswordState(of: .pin1)
    let second = try readPasswordState(of: .pin2)
    if !first.requiresReset { try Self.requireIssuedPin(first) }
    if !second.requiresReset { try Self.requireIssuedPin(second) }
    switch target {
    case .activation(let needs):
      guard needs.any, !needs.pin1 || first.requiresReset, !needs.pin2 || second.requiresReset
      else {
        throw ActivationGateError.alreadyActivated
      }
    case .recoverPin1:
      if !first.requiresReset { try Self.requireIssuedPin(second) }
    case .recoverPin2:
      if !second.requiresReset { try Self.requireIssuedPin(first) }
    }
  }
}
