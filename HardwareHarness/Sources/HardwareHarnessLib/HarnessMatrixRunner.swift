// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Orchestrates the 4-card x 2-interface parity test matrix over any
/// ``HarnessSessionOpener``, recording sanitized pass/fail step results.
public enum HarnessMatrixRunner {
  /// Number of certificate slots expected on FINEID Thales S4-1 v4.0 cards.
  private static let thalesExpectedCertificateCount = 6

  /// Executes the matrix for one card profile and interface.
  public static func run(
    profile: HarnessCardProfile,
    interface: HarnessInterface,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    allowDestructive: Bool
  ) -> [HarnessStepResult] {
    switch interface {
    case .contact:
      runContactMatrix(
        profile: profile,
        opener: opener,
        credentials: credentials,
        allowDestructive: allowDestructive
      )

    case .nfc:
      runContactlessMatrix(
        profile: profile,
        opener: opener,
        credentials: credentials,
        allowDestructive: allowDestructive
      )
    }
  }

  /// Runs one step closure and captures any thrown error as a sanitized FAIL.
  internal static func recordStep(
    name: String,
    _ body: () throws -> String
  ) -> HarnessStepResult {
    do {
      return HarnessStepResult(name: name, passed: true, detail: try body())
    } catch {
      return HarnessStepResult(name: name, passed: false, detail: sanitizeError(error))
    }
  }

  private static func runContactMatrix(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    allowDestructive: Bool
  ) -> [HarnessStepResult] {
    if profile == .finnishPassport {
      return [
        HarnessStepResult(
          name: "contact.unsupported",
          passed: false,
          detail: "Finnish Passport is contactless (NFC) only"
        )
      ]
    }
    var results: [HarnessStepResult] = []
    results.append(contactInspectStep(profile: profile, opener: opener))
    if profile == .esteid2025 {
      results.append(
        recordStep(name: "contact.ef5007") {
          try opener.withSession(resetOnExit: false) { channel in
            try HarnessCardActions.verifyEstonian2025DocumentNumberPresence(
              over: CardOperations(channel: channel)
            )
          }
        }
      )
    }
    results.append(contactCertsStep(profile: profile, opener: opener))
    if profile == .gemaltoS41V31 {
      results.append(gemaltoT0FallbackStep(opener: opener))
    }
    appendContactCredentialSteps(
      profile: profile,
      opener: opener,
      credentials: credentials,
      allowDestructive: allowDestructive,
      into: &results
    )
    return results
  }

  private static func appendContactCredentialSteps(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    allowDestructive: Bool,
    into results: inout [HarnessStepResult]
  ) {
    if allowDestructive {
      results.append(
        recordStep(name: "contact.unblockPin1") {
          try opener.withSession(resetOnExit: false) { channel in
            try HarnessCardActions.unblockContact(
              over: channel,
              role: .pin1,
              credentials: credentials
            )
          }
        }
      )
    }
    if credentials.pin1Path != nil {
      results.append(
        recordStep(name: "contact.verifyPin1") {
          try opener.withSession(resetOnExit: false) { channel in
            try HarnessCardActions.verifyContactPin(
              over: channel,
              role: .pin1,
              credentials: credentials
            )
          }
        }
      )
    }
    if profile == .idemiaCosmoX {
      appendOrganizationSigningSteps(
        opener: opener,
        credentials: credentials,
        into: &results
      )
    }
  }

  private static func contactInspectStep(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener
  ) -> HarnessStepResult {
    recordStep(name: "contact.inspect") {
      let summary = try opener.withSession(resetOnExit: false) { channel in
        try HarnessCardActions.inspectContact(
          over: channel,
          answerToReset: opener.answerToReset
        )
      }
      if profile == .idemiaCosmoX {
        guard summary.contains("numbering=organization") else {
          throw HarnessError.stepFailed(
            step: "contact.inspect",
            detail: "expected organization numbering, got: \(summary)"
          )
        }
      } else if profile == .esteid2025 {
        guard summary.contains("numbering=estonian2025") else {
          throw HarnessError.stepFailed(
            step: "contact.inspect",
            detail: "expected estonian2025 numbering, got: \(summary)"
          )
        }
      }
      return summary
    }
  }

  private static func contactCertsStep(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener
  ) -> HarnessStepResult {
    recordStep(name: "contact.certs") {
      let summaries = try opener.withSession(resetOnExit: false) { channel in
        try HarnessCardActions.readCertificates(over: CardOperations(channel: channel))
      }
      let slots = Set(summaries.map(\.slot))
      guard slots.contains(.authentication), slots.contains(.qualifiedSignature) else {
        throw HarnessError.stepFailed(
          step: "contact.certs",
          detail: "missing auth or qualified certificate (found \(summaries.count))"
        )
      }
      if profile == .thalesS41V40, summaries.count < Self.thalesExpectedCertificateCount {
        throw HarnessError.stepFailed(
          step: "contact.certs",
          detail: "expected \(Self.thalesExpectedCertificateCount) certs, found \(summaries.count)"
        )
      }
      let tokens = summaries.map { $0.formattedToken() }.joined(separator: ", ")
      return "count=\(summaries.count) [\(tokens)]"
    }
  }

  private static func gemaltoT0FallbackStep(
    opener: any HarnessSessionOpener
  ) -> HarnessStepResult {
    recordStep(name: "contact.t0Fallback") {
      let offers = SmartCardProtocolNegotiation.offers(answerToReset: opener.answerToReset)
      guard offers.contains(.t0) else {
        throw HarnessError.stepFailed(
          step: "contact.t0Fallback",
          detail: "protocol negotiation offers did not include T=0"
        )
      }
      let numbering = try opener.withForcedT0Session { channel -> CredentialReferenceSet in
        let operations = CardOperations(channel: channel)
        try operations.selectCardApplication()
        return try operations.resolveCredentialReferences()
      }
      return "T=0 session succeeded (numbering=\(HarnessCardActions.formatNumbering(numbering)))"
    }
  }

  private static func appendOrganizationSigningSteps(
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    into results: inout [HarnessStepResult]
  ) {
    if credentials.pin1Path != nil {
      results.append(
        recordStep(name: "contact.authSign") {
          try opener.withSession(resetOnExit: false) { channel in
            try HarnessCardActions.verifyContactSigning(
              over: channel,
              role: .pin1,
              credentials: credentials
            )
          }
        }
      )
    }
    if credentials.pin2Path != nil {
      results.append(
        recordStep(name: "contact.qualifiedSign") {
          try opener.withSession(resetOnExit: false) { channel in
            try HarnessCardActions.verifyContactSigning(
              over: channel,
              role: .pin2,
              credentials: credentials
            )
          }
        }
      )
    }
  }

  private static func sanitizeError(_ error: any Error) -> String {
    if let harnessError = error as? HarnessError {
      return harnessError.description
    }
    return String(describing: error)
  }
}
