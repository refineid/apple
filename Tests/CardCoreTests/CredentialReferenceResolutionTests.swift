// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import CardCore

/// The reference-numbering resolver over a scripted channel: the
/// counter-safe VERIFY status probe (S1 v4.2 §3.5.1.1) against the
/// citizen numbering first, then the S4-2 v4.0 §4.2 numbering when the
/// citizen reference is absent.
@Suite
internal struct CredentialReferenceResolutionTests {
  /// Both Finnish profiles begin with the same full allowance (S1 and S4-2).
  private static func pristine() throws -> RetryCount {
    try #require(RetryCount(attemptsRemaining: RetryCount.pristineAllowance))
  }

  @Test
  internal func citizenAnswerShortCircuitsTheResolution() throws {
    let channel = TypedScriptedChannel(exchanges: [
      (
        .readRetryCounter(role: .pin1, references: .citizen),
        .status(.pinIncorrect(remaining: try Self.pristine()))
      )
    ])
    let operations = CardOperations(channel: channel)
    #expect(try operations.resolveCredentialReferences() == .citizen)
    // The second call answers from session memory, sending nothing.
    #expect(try operations.resolveCredentialReferences() == .citizen)
    #expect(channel.isExhausted)
  }

  @Test
  internal func absentCitizenReferenceResolvesOrganization() throws {
    // 6A88 (referenced data not found) is the organization card's
    // answer to the citizen PIN1 reference; the PIN AUTH object then
    // confirms the S4-2 numbering with a retry count.
    let channel = TypedScriptedChannel(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .status(.referenceDataNotFound)),
      (
        .readRetryCounter(role: .pin1, references: .organization),
        .status(.pinIncorrect(remaining: try Self.pristine()))
      ),
    ])
    let operations = CardOperations(channel: channel)
    #expect(try operations.resolveCredentialReferences() == .organization)
    #expect(channel.isExhausted)
  }

  @Test
  internal func unrecognisedAnswersFallBackToCitizen() throws {
    // A card answering neither probe recognisably resolves to citizen,
    // preserving the behaviour every caller had before this seam.
    let channel = TypedScriptedChannel(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .status(.referenceDataNotFound)),
      (
        .readRetryCounter(role: .pin1, references: .organization),
        .status(.other(Iso7816Values.swIncorrectParameters))
      ),
      (.readRetryCounter(role: .pin1, references: .estonian2025), .status(.referenceDataNotFound)),
    ])
    let operations = CardOperations(channel: channel)
    #expect(try operations.resolveCredentialReferences() == .citizen)
    #expect(channel.isExhausted)
  }

  @Test
  internal func retryProbesResolveAndReuseTheNumbering() throws {
    let full = try Self.pristine()
    // The PIN1 probe pair resolves the numbering; PIN2 and the PUK
    // then probe their organization objects directly (S4-2 v4.0
    // §4.2-4.3), the PUK through its own VERIFY status probe because
    // the citizen PIN-container does not exist there.
    let channel = TypedScriptedChannel(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .status(.referenceDataNotFound)),
      (
        .readRetryCounter(role: .pin1, references: .organization),
        .status(.pinIncorrect(remaining: full))
      ),
      (
        .readRetryCounter(role: .pin2, references: .organization),
        .status(.pinIncorrect(remaining: full))
      ),
      (
        .readRetryCounter(role: .puk, references: .organization),
        .status(.pinIncorrect(remaining: full))
      ),
    ])
    let report = try CardOperations(channel: channel).probeCredentials()
    #expect(report.pin1 == .remaining(full))
    #expect(report.pin2 == .remaining(full))
    #expect(report.puk == .remaining(full))
    #expect(channel.isExhausted)
  }

  @Test
  internal func pukProbeFallsBackToTheOrganizationObject() throws {
    let full = try Self.pristine()
    // An unresolved session still tries the citizen PIN-container
    // first; a refusal outside the modelled credential states falls
    // back to the PIN PUK object's VERIFY status probe (S4-2 v4.0
    // §4.3.2).
    let channel = TypedScriptedChannel(exchanges: [
      (
        .readCredentialAttributes(role: .puk, references: .citizen),
        .status(.other(Iso7816Values.swIncorrectParameters))
      ),
      (
        .readRetryCounter(role: .puk, references: .organization),
        .status(.pinIncorrect(remaining: full))
      ),
    ])
    let outcome = try CardOperations(channel: channel)
      .probeRetryCounter(role: .puk)
    #expect(outcome == .remaining(full))
    #expect(channel.isExhausted)
  }
}
