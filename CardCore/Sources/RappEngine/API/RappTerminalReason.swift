// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Why an operation ended without completing: the registered error name
/// (RAPP v26.12.29 section 10.3).
public enum RappTerminalReason: Sendable, Equatable, CaseIterable {
  /// Another operation of the session was live.
  case busy
  /// The card did not answer.
  case cardError
  /// The identifier was already used on the session.
  case duplicateOperation
  /// The lifetime was zero.
  case invalidLifetime
  /// The deadline passed before the card was commanded.
  case operationExpired
  /// The custodian could not carry the operation out.
  case operationFailed
  /// The card's remaining attempts are reserved for its issuer's software.
  case retryFloor
  /// The pairing does not grant the profile.
  case unauthorized
  /// A parameter is not supported.
  case unsupportedParameter
  /// The holder declined.
  case userCancelled
}
