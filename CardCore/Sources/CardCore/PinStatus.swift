// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// A local management snapshot for one card insertion.
public struct PinStatus: Equatable, Sendable {
  /// Presentation of a complete set of plausible counters.
  public enum Severity: Equatable, Sendable {
    /// At least one credential is blocked or down to its last attempt.
    case critical
    /// All counters are full for this profile.
    case pristine
    /// At least one counter is below full but above the retry floor.
    case warning
  }

  private let report: CredentialProbeReport

  /// Remaining PIN 1 attempts, when readable.
  public var pin1Remaining: RetryCount? { remaining(report.pin1) }

  /// Remaining PIN 2 attempts, when readable.
  public var pin2Remaining: RetryCount? { remaining(report.pin2) }

  /// Remaining PUK attempts, when readable.
  public var pukRemaining: RetryCount? { remaining(report.puk) }

  /// Whether a first-use PIN 2 change is required before signing.
  public var pin2RequiresChange: Bool { report.pin2RequiresChangeBeforeSigning }

  /// A partial reading cannot determine the overall health of the card.
  public var severity: Severity? {
    guard let pin1Remaining, let pin2Remaining, let pukRemaining else { return nil }
    let counts = [pin1Remaining, pin2Remaining, pukRemaining]
    if counts.contains(where: { $0.attemptsRemaining <= RetryCount.lowAttemptCeiling }) {
      return .critical
    }
    return counts.allSatisfy { $0.isPristine(allowance: report.pristineAllowance) }
      ? .pristine : .warning
  }

  /// Interprets an existing probe without issuing card commands.
  public init(report: CredentialProbeReport) {
    self.report = report
  }

  internal static func isUsable(
    _ outcome: RetryProbeOutcome,
    numbering: CredentialReferenceSet
  ) -> Bool {
    switch outcome {
    case .remaining(let count):
      return !count.isBlocked
        && RetryFloor.evaluate(
          freshReading: count, maximumAttempts: numbering.pristineRetryAllowance)
          == .proceed

    case .verified:
      return true

    case .invalidated, .locked, .noInformation, .other:
      return false
    }
  }

  /// Determines availability independently for each key.
  ///
  /// A blocked command can reach the card under RetryFloor to obtain a
  /// truthful response. It still cannot authenticate or sign.
  internal func permits(_ key: CardSigningKey, on kind: DocumentKind) -> Bool {
    guard kind.references == report.numbering else { return false }
    let outcome: RetryProbeOutcome
    switch key {
    case .authentication:
      outcome = report.pin1

    case .qualifiedSignature:
      if kind == .estonianId2025, report.pin2ChangeRecord != .changed { return false }
      outcome = report.pin2
    }
    return Self.isUsable(outcome, numbering: report.numbering)
  }

  private func remaining(_ outcome: RetryProbeOutcome) -> RetryCount? {
    switch outcome {
    case .remaining(let count):
      count.attemptsRemaining <= report.pristineAllowance ? count : nil

    case .locked:
      RetryCount(attemptsRemaining: 0)

    case .invalidated, .noInformation, .other, .verified:
      nil
    }
  }
}
