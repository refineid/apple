// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// One counter-safe reading of all three credentials.
public struct CredentialProbeReport: Equatable, Sendable {
  /// PIN1 probe outcome (VERIFY probe form).
  public let pin1: RetryProbeOutcome

  /// PIN2 probe outcome (VERIFY probe form).
  public let pin2: RetryProbeOutcome

  /// PUK probe outcome (GET DATA PIN-container form or VERIFY status probe).
  public let puk: RetryProbeOutcome

  /// The exact credential profile resolved by this session.
  public let numbering: CredentialReferenceSet

  /// First-use evidence for EstEID 2025, unreadable if absent or unavailable.
  public let pin2ChangeRecord: PinChangeRecord

  /// The card profile determines the full retry allowance.
  public var pristineAllowance: UInt8 { numbering.pristineRetryAllowance }

  /// Positive evidence that EstEID 2025 requires a first-use PIN 2 change.
  ///
  /// The absence of this warning cannot establish signing readiness.
  public var pin2RequiresChangeBeforeSigning: Bool {
    numbering == .estonian2025 && pin2ChangeRecord == .unchanged
  }

  /// Whether this report came from an Estonian eID application.
  public var isEstonianCard: Bool { numbering.isEstonian }

  /// The typed retry state, available only when all three probes
  /// returned counters.
  ///
  /// This is diagnostic state. Authentication evaluates the fresh PIN1
  /// outcome alone because PIN2 and PUK are not consumed by that operation.
  public var retryState: CredentialRetryState? {
    guard
      case .remaining(let pin1Count) = pin1,
      case .remaining(let pin2Count) = pin2,
      case .remaining(let pukCount) = puk
    else {
      return nil
    }
    return CredentialRetryState(pin1: pin1Count, pin2: pin2Count, puk: pukCount)
  }

  /// Captures the profile and first-use evidence alongside the three probes.
  public init(
    pin1: RetryProbeOutcome,
    pin2: RetryProbeOutcome,
    puk: RetryProbeOutcome,
    numbering: CredentialReferenceSet,
    pin2ChangeRecord: PinChangeRecord = .unreadable
  ) {
    self.pin1 = pin1
    self.pin2 = pin2
    self.puk = puk
    self.numbering = numbering
    self.pin2ChangeRecord = pin2ChangeRecord
  }
}
