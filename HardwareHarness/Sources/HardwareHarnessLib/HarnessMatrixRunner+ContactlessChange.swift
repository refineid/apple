// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Self-restoring contactless PIN rotation helpers split from
/// ``HarnessMatrixRunner``.
extension HarnessMatrixRunner {
  /// Executes a standalone self-restoring contactless PIN change (`orig -> temp -> orig`)
  /// using either CAN-PACE or organizational PACE(PIN).
  public static func runSelfRestoringContactlessChange(
    role: CredentialRole,
    organization: Bool,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> HarnessStepResult {
    if organization {
      return organizationSelfRestoringChangeStep(
        role: role,
        opener: opener,
        credentials: credentials
      )
    }
    return canSelfRestoringChangeStep(
      role: role,
      opener: opener,
      credentials: credentials
    )
  }

  /// Rotates PIN 1 or PIN 2 on a contactless organizational card via
  /// `PACE(PIN)` and restores the original PIN on a fresh reset session.
  internal static func organizationSelfRestoringChangeStep(
    role: CredentialRole,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> HarnessStepResult {
    let stepName = role == .pin1 ? "nfc.orgChangePin1" : "nfc.orgChangePin2"
    return recordStep(name: stepName) {
      try runOrganizationChangePair(role: role, opener: opener, credentials: credentials)
      return "rotated \(role) over PACE(\(role)) and restored original"
    }
  }

  private static func runOrganizationChangePair(
    role: CredentialRole,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) throws {
    switch role {
    case .pin1:
      let original = try credentials.requirePin1Entry()
      let alternate = try credentials.requireAlternatePin1Entry()
      try executeOrganizationPin1Change(current: original, new: alternate, opener: opener)
      try executeOrganizationPin1Change(current: alternate, new: original, opener: opener)

    case .pin2:
      let original = try credentials.requirePin2Entry()
      let alternate = try credentials.requireAlternatePin2Entry()
      try executeOrganizationPin2Change(current: original, new: alternate, opener: opener)
      try executeOrganizationPin2Change(current: alternate, new: original, opener: opener)

    case .puk:
      throw HarnessError.invalidUsage("cannot change PUK role")
    }
  }

  private static func executeOrganizationPin1Change(
    current: Pin1Entry,
    new: Pin1Entry,
    opener: any HarnessSessionOpener
  ) throws {
    try opener.withSession(resetOnExit: true) { channel in
      try HarnessCardActions.changeOrganizationContactlessStep(
        over: channel,
        role: .pin1,
        currentPin1: current,
        newPin1: new
      )
    }
  }

  private static func executeOrganizationPin2Change(
    current: Pin2Entry,
    new: Pin2Entry,
    opener: any HarnessSessionOpener
  ) throws {
    try opener.withSession(resetOnExit: true) { channel in
      try HarnessCardActions.changeOrganizationContactlessStep(
        over: channel,
        role: .pin2,
        currentPin2: current,
        newPin2: new
      )
    }
  }

  private static func canSelfRestoringChangeStep(
    role: CredentialRole,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> HarnessStepResult {
    let stepName = role == .pin1 ? "nfc.canChangePin1" : "nfc.canChangePin2"
    return recordStep(name: stepName) {
      let accessNumber = try credentials.requireCardAccessNumber()
      try runCanChangePair(
        role: role,
        accessNumber: accessNumber,
        opener: opener,
        credentials: credentials
      )
      return "rotated \(role) over CAN-PACE and restored original"
    }
  }

  private static func runCanChangePair(
    role: CredentialRole,
    accessNumber: CardAccessNumber,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) throws {
    switch role {
    case .pin1:
      let original = try credentials.requirePin1Entry()
      let alternate = try credentials.requireAlternatePin1Entry()
      try executeCanChangePin1(
        accessNumber: accessNumber,
        current: original,
        new: alternate,
        opener: opener
      )
      try executeCanChangePin1(
        accessNumber: accessNumber,
        current: alternate,
        new: original,
        opener: opener
      )

    case .pin2:
      let original = try credentials.requirePin2Entry()
      let alternate = try credentials.requireAlternatePin2Entry()
      try executeCanChangePin2(
        accessNumber: accessNumber,
        current: original,
        new: alternate,
        opener: opener
      )
      try executeCanChangePin2(
        accessNumber: accessNumber,
        current: alternate,
        new: original,
        opener: opener
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot change PUK role")
    }
  }

  private static func executeCanChangePin1(
    accessNumber: CardAccessNumber,
    current: Pin1Entry,
    new: Pin1Entry,
    opener: any HarnessSessionOpener
  ) throws {
    let report = try opener.withSession(resetOnExit: true) { channel in
      try ContactlessPinManagement.changePin1(
        over: channel,
        accessNumber: accessNumber,
        current: current.issue().consumeForSingleTransmission(),
        new: new.issue().consumeForSingleTransmission()
      )
    }
    guard report.outcome == .success else {
      throw HarnessError.stepFailed(
        step: "nfc.canChangePin1",
        detail: HarnessCardActions.formatContactlessOutcome(report.outcome)
      )
    }
  }

  private static func executeCanChangePin2(
    accessNumber: CardAccessNumber,
    current: Pin2Entry,
    new: Pin2Entry,
    opener: any HarnessSessionOpener
  ) throws {
    let report = try opener.withSession(resetOnExit: true) { channel in
      try ContactlessPinManagement.changePin2(
        over: channel,
        accessNumber: accessNumber,
        current: current.issue().consumeForSingleTransmission(),
        new: new.issue().consumeForSingleTransmission()
      )
    }
    guard report.outcome == .success else {
      throw HarnessError.stepFailed(
        step: "nfc.canChangePin2",
        detail: HarnessCardActions.formatContactlessOutcome(report.outcome)
      )
    }
  }
}
