// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Progress observed inside one synchronous card operation.
///
/// Only completed rounds, public file lengths and operation boundaries
/// are reported. No APDU, credential or document content leaves the worker.
public enum CardOperationProgress: Equatable, Sendable {
  /// Distinct bytes retained from a certificate of known DER length.
  case certificate(accepted: Int, total: Int)
  /// A completed PACE exchange.
  case pace(Round)
  /// Verified signatures recorded for a single batch.
  case recordedSignatures(completed: Int, total: Int)
  /// The operation has reached the signature command sequence.
  case signing
  /// The operation has reached the credential check.
  case verifying

  /// Completed exchanges in the PACE handshake (BSI TR-03110-2).
  public enum Round: Int, CaseIterable, Sendable {
    case agreement = 3
    case confirmation = 4
    case mapping = 2
    case nonce = 1
  }

  /// Installed on the card worker only for the lifetime of the operation.
  @TaskLocal public static var observer: (@Sendable (Self) -> Void)?
}
