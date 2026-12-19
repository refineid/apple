// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Shared zero-PII formatting helpers and retry-floor guards used by contact
/// and contactless hardware harness operations.
public enum HarnessCardActions {
  /// Formats a ``RetryProbeOutcome`` without leaking sensitive data.
  public static func formatRetry(_ outcome: RetryProbeOutcome?) -> String {
    guard let outcome else { return "n/a" }
    switch outcome {
    case .invalidated:
      return "invalidated"

    case .locked:
      return "locked"

    case .noInformation:
      return "noInfo"

    case .other(let status):
      return String(format: "sw=%04X", status)

    case .remaining(let count):
      return "remaining=\(count.attemptsRemaining)"

    case .verified:
      return "verified"
    }
  }

  /// Formats a ``CredentialReferenceSet`` label.
  public static func formatNumbering(_ numbering: CredentialReferenceSet) -> String {
    switch numbering {
    case .citizen:
      "citizen"

    case .estonian2018:
      "estonian2018"

    case .estonian2025:
      "estonian2025"

    case .organization:
      "organization"
    }
  }

  /// Evaluates ``RetryFloor`` before any credential-bearing APDU and throws
  /// ``HarnessError/stepFailed(step:detail:)`` if sending would risk locking
  /// the card.
  public static func ensureRetryFloorAllows(
    role: CredentialRole,
    on operations: CardOperations,
    stepName: String
  ) throws {
    let probe = try operations.probeRetryCounter(role: role)
    let verdict = RetryFloor.evaluate(
      probeOutcome: probe,
      presenting: role,
      maximumAttempts: operations.pristineRetryAllowance
    )
    guard verdict == .proceed else {
      throw HarnessError.stepFailed(
        step: stepName,
        detail: "retry floor refused (\(verdict), probe=\(formatRetry(probe)))"
      )
    }
  }

  /// Formats a ``ContactlessPinManagement/Outcome`` concisely.
  public static func formatContactlessOutcome(
    _ outcome: ContactlessPinManagement.Outcome
  ) -> String {
    switch outcome {
    case .accessNumberRejected:
      return "accessNumberRejected"

    case .credentialInvalidated:
      return "credentialInvalidated"

    case .locked:
      return "locked"

    case .pinLengthRefused(let role):
      return "pinLengthRefused(\(role))"

    case .retryFloorRefused(let verdict, let probe):
      return "retryFloorRefused(\(verdict),\(formatRetry(probe)))"

    case .success:
      return "success"

    case .wrongCredential(let remaining):
      return "wrongCredential(remaining=\(remaining.attemptsRemaining))"
    }
  }

  /// Formats an ``OrganizationPinManagement/Outcome`` concisely.
  public static func formatOrganizationOutcome(
    _ outcome: OrganizationPinManagement.Outcome
  ) -> String {
    switch outcome {
    case .locked:
      return "locked"

    case .retryFloorRefused(let verdict, let probe):
      return "retryFloorRefused(\(verdict),\(formatRetry(probe)))"

    case .success:
      return "success"

    case .wrongCredential(let remaining):
      return "wrongCredential(remaining=\(remaining.attemptsRemaining))"
    }
  }
}
