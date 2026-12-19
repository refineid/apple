// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// One sanitized check outcome emitted by the hardware harness.
public struct HarnessStepResult: Equatable, Sendable {
  /// Machine-readable step identifier (for example `contact.inspect`).
  public let name: String

  /// Whether the step satisfied its contract.
  public let passed: Bool

  /// Sanitized technical summary (counts, status words, models; never PII or digits).
  public let detail: String

  /// Creates one step outcome record.
  public init(name: String, passed: Bool, detail: String) {
    self.name = name
    self.passed = passed
    self.detail = detail
  }

  /// Formats a multi-step matrix report with overall pass/fail tally.
  public static func formatReport(
    title: String,
    results: [Self]
  ) -> String {
    let passedCount = results.filter(\.passed).count
    var lines = ["=== \(title) ==="]
    lines.append(contentsOf: results.map { $0.formattedLine() })
    let verdict = passedCount == results.count ? "PASS" : "FAIL"
    lines.append("Result: \(verdict) (\(passedCount)/\(results.count) steps passed)")
    return lines.joined(separator: "\n")
  }

  /// Formats one result line for terminal output.
  public func formattedLine() -> String {
    let status = passed ? "PASS" : "FAIL"
    return "[\(status)] \(name): \(detail)"
  }
}
