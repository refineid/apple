// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Contactless NFC hardware verification operations (CAN-PACE and org PACE).
extension HarnessCardActions {
  /// Inspects a contactless card over CAN-PACE via ``ContactlessInspection``.
  public static func inspectContactless(
    over channel: any CardChannel,
    credentials: HarnessCredentialSet
  ) throws -> (snapshot: ContactlessInspection.Snapshot, summary: String) {
    let accessNumber = try credentials.requireCardAccessNumber()
    let snapshot = try ContactlessInspection.inspect(
      over: channel,
      accessNumber: accessNumber
    )
    var parts: [String] = [
      "numbering=\(formatNumbering(snapshot.numbering))",
      "pin1=\(formatRetry(snapshot.pin1))",
      "pin2=\(formatRetry(snapshot.pin2))",
      "puk=\(formatRetry(snapshot.puk))",
    ]
    if snapshot.numbering == .estonian2025 {
      parts.append("pin2RequiresChange=\(snapshot.pin2RequiresChange)")
    }
    parts.append("serials=\(snapshot.chipSerial != nil ? "present" : "absent")")
    return (snapshot, parts.joined(separator: " "))
  }

  /// Opens CAN-PACE and reads the full eMRTD application (DG1, DG2, DG7,
  /// EF.SOD, DG14 Chip Authentication, DG15 Active Authentication).
  public static func readTravelDocumentContactless(
    over channel: any CardChannel,
    credentials: HarnessCredentialSet
  ) throws -> (document: TravelDocumentData, summary: HarnessTravelDocumentSummary) {
    let accessNumber = try credentials.requireCardAccessNumber()
    try? CardOperations(channel: channel).selectMainFile()
    let keys = try PaceEstablishment(channel: channel).establish(
      with: PacePassword(cardAccessNumber: accessNumber)
    ).keys
    let secureChannel = SecureMessagingChannel(wrapping: channel, sessionKeys: keys)
    let document = try CardOperations.readTravelDocument(over: secureChannel, selection: .all)
    return (document, HarnessTravelDocumentSummary(document: document))
  }

  /// Opens CAN-PACE, reads certificates over SM, and optionally verifies
  /// EstEID 2025 `DF.DD / EF.5007` presence over PACE SM.
  public static func readContactlessCertsAndDocumentPresence(
    over channel: any CardChannel,
    credentials: HarnessCredentialSet,
    includeEstonianDocumentNumber: Bool
  ) throws -> String {
    let accessNumber = try credentials.requireCardAccessNumber()
    try? CardOperations(channel: channel).selectMainFile()
    let (_, operations) = try CardOperations.openCanSecureChannel(
      over: channel,
      accessNumber: accessNumber,
      prefersEstonian2018: false,
      diagnostic: nil
    )
    try operations.selectCardApplication()
    _ = try operations.resolveCredentialReferences()
    var parts: [String] = []
    if includeEstonianDocumentNumber {
      parts.append(try verifyEstonian2025DocumentNumberPresence(over: operations))
    }
    let certs = try readCertificates(over: operations)
    parts.append("certs=\(certs.map { $0.formattedToken() }.joined(separator: ","))")
    return parts.joined(separator: " ")
  }

  /// Opens CAN-PACE and confirms that selecting eMRTD returns
  /// ``CardOperationError/travelDocumentNotPresent`` (expected on EstEID 2025).
  public static func expectTravelDocumentAbsent(
    over channel: any CardChannel,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let accessNumber = try credentials.requireCardAccessNumber()
    try? CardOperations(channel: channel).selectMainFile()
    let keys = try PaceEstablishment(channel: channel).establish(
      with: PacePassword(cardAccessNumber: accessNumber)
    ).keys
    let secureChannel = SecureMessagingChannel(wrapping: channel, sessionKeys: keys)
    let operations = CardOperations(channel: secureChannel)
    do {
      try operations.selectTravelDocumentApplication()
      throw HarnessError.stepFailed(
        step: "nfc.emrtdNotPresent",
        detail: "unexpectedly selected eMRTD application"
      )
    } catch CardOperationError.travelDocumentNotPresent {
      return "emrtdNotPresent confirmed"
    }
  }

  /// Unblocks `role` over CAN-PACE via ``ContactlessPinManagement``.
  public static func unblockContactlessCan(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let accessNumber = try credentials.requireCardAccessNumber()
    let puk = try credentials.requirePuk()
    let report: ContactlessPinManagement.Report
    switch role {
    case .pin1:
      let entry = try credentials.requirePin1Entry()
      report = try ContactlessPinManagement.unblockPin1(
        over: channel,
        accessNumber: accessNumber,
        puk: puk.consumeForSingleTransmission(),
        new: entry.issue().consumeForSingleTransmission()
      )

    case .pin2:
      let entry = try credentials.requirePin2Entry()
      report = try ContactlessPinManagement.unblockPin2(
        over: channel,
        accessNumber: accessNumber,
        puk: puk.consumeForSingleTransmission(),
        new: entry.issue().consumeForSingleTransmission()
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot unblock PUK role")
    }
    guard report.outcome == .success else {
      throw HarnessError.stepFailed(
        step: "nfc.unblock",
        detail: formatContactlessOutcome(report.outcome)
      )
    }
    let numbering = report.numbering.map(formatNumbering) ?? "unknown"
    return "unblocked \(role) over CAN-PACE (\(numbering))"
  }

  /// Verifies PIN 1 or PIN 2 inside a CAN-PACE secure messaging channel.
  public static func verifyContactlessCanPin(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let accessNumber = try credentials.requireCardAccessNumber()
    try? CardOperations(channel: channel).selectMainFile()
    let (_, operations) = try CardOperations.openCanSecureChannel(
      over: channel,
      accessNumber: accessNumber,
      prefersEstonian2018: false,
      diagnostic: nil
    )
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    try ensureRetryFloorAllows(role: role, on: operations, stepName: "nfc.verify")
    switch role {
    case .pin1:
      let entry = try credentials.requirePin1Entry()
      try operations.verifyPin1(entry.issue().consumeForSingleTransmission())

    case .pin2:
      let entry = try credentials.requirePin2Entry()
      try operations.verifyPin2(entry.issue().consumeForSingleTransmission())

    case .puk:
      throw HarnessError.invalidUsage("cannot verify PUK role")
    }
    return "verified \(role) inside CAN-PACE (\(formatNumbering(numbering)))"
  }

  /// Unblocks `role` on an organizational card via ``OrganizationPinManagement``
  /// (`PACE(PUK)` + `RESET RETRY COUNTER`).
  public static func unblockOrganizationContactless(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let puk = try credentials.requirePuk()
    let outcome: OrganizationPinManagement.Outcome
    switch role {
    case .pin1:
      let entry = try credentials.requirePin1Entry()
      outcome = try OrganizationPinManagement.unblockPin1(
        over: channel,
        puk: puk.consumeForSingleTransmission(),
        new: entry.issue().consumeForSingleTransmission()
      )

    case .pin2:
      let entry = try credentials.requirePin2Entry()
      outcome = try OrganizationPinManagement.unblockPin2(
        over: channel,
        puk: puk.consumeForSingleTransmission(),
        new: entry.issue().consumeForSingleTransmission()
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot unblock PUK role")
    }
    guard outcome == .success else {
      throw HarnessError.stepFailed(
        step: "nfc.orgUnblock",
        detail: formatOrganizationOutcome(outcome)
      )
    }
    return "reset \(role) over PACE(PUK)"
  }

  /// Performs one half of an organizational contactless PIN change
  /// (`PACE(PIN1/PIN2)` + `CHANGE REFERENCE DATA`).
  public static func changeOrganizationContactlessStep(
    over channel: any CardChannel,
    role: CredentialRole,
    currentPin1: Pin1Entry? = nil,
    newPin1: Pin1Entry? = nil,
    currentPin2: Pin2Entry? = nil,
    newPin2: Pin2Entry? = nil
  ) throws {
    let outcome: OrganizationPinManagement.Outcome
    switch role {
    case .pin1:
      guard let currentPin1, let newPin1 else {
        throw HarnessError.missingCredential(role: "PIN1")
      }
      outcome = try OrganizationPinManagement.changePin1(
        over: channel,
        current: currentPin1,
        new: newPin1.issue().consumeForSingleTransmission()
      )

    case .pin2:
      guard let currentPin2, let newPin2 else {
        throw HarnessError.missingCredential(role: "PIN2")
      }
      outcome = try OrganizationPinManagement.changePin2(
        over: channel,
        current: currentPin2,
        new: newPin2.issue().consumeForSingleTransmission()
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot change PUK role")
    }
    guard outcome == .success else {
      throw HarnessError.stepFailed(
        step: "nfc.orgChange",
        detail: formatOrganizationOutcome(outcome)
      )
    }
  }
}
