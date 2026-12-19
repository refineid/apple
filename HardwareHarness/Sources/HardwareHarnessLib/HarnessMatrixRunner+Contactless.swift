// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Contactless NFC matrix workflows split from ``HarnessMatrixRunner``.
extension HarnessMatrixRunner {
  /// Executes the contactless matrix for `profile`, resetting the contactless
  /// slot after every independent PACE step.
  internal static func runContactlessMatrix(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    allowDestructive: Bool
  ) -> [HarnessStepResult] {
    if profile == .idemiaCosmoX {
      return runOrganizationContactlessMatrix(
        opener: opener,
        credentials: credentials,
        allowDestructive: allowDestructive
      )
    }
    if profile == .finnishPassport {
      return runPassportContactlessMatrix(opener: opener, credentials: credentials)
    }
    var results = [
      contactlessInspectStep(profile: profile, opener: opener, credentials: credentials)
    ]
    appendContactlessReadSteps(
      profile: profile,
      opener: opener,
      credentials: credentials,
      into: &results
    )
    appendContactlessCredentialSteps(
      opener: opener,
      credentials: credentials,
      allowDestructive: allowDestructive,
      into: &results
    )
    return results
  }

  private static func appendContactlessReadSteps(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    into results: inout [HarnessStepResult]
  ) {
    if profile == .esteid2025 {
      results.append(estonianContactlessDfddStep(opener: opener, credentials: credentials))
      results.append(
        recordStep(name: "nfc.emrtdNotPresent") {
          try opener.withSession(resetOnExit: true) { channel in
            try HarnessCardActions.expectTravelDocumentAbsent(
              over: channel,
              credentials: credentials
            )
          }
        }
      )
    } else {
      results.append(
        travelDocumentStep(profile: profile, opener: opener, credentials: credentials)
      )
    }
  }

  private static func appendContactlessCredentialSteps(
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    allowDestructive: Bool,
    into results: inout [HarnessStepResult]
  ) {
    if allowDestructive {
      results.append(
        recordStep(name: "nfc.unblockPin1") {
          try opener.withSession(resetOnExit: true) { channel in
            try HarnessCardActions.unblockContactlessCan(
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
        recordStep(name: "nfc.verifyPin1") {
          try opener.withSession(resetOnExit: true) { channel in
            try HarnessCardActions.verifyContactlessCanPin(
              over: channel,
              role: .pin1,
              credentials: credentials
            )
          }
        }
      )
    }
  }

  private static func contactlessInspectStep(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> HarnessStepResult {
    recordStep(name: "nfc.inspect") {
      let (snapshot, summary) = try opener.withSession(resetOnExit: true) { channel in
        try HarnessCardActions.inspectContactless(over: channel, credentials: credentials)
      }
      if profile == .esteid2025, snapshot.numbering != .estonian2025 {
        throw HarnessError.stepFailed(
          step: "nfc.inspect",
          detail: "expected estonian2025 numbering, got: \(summary)"
        )
      }
      guard snapshot.puk != nil else {
        throw HarnessError.stepFailed(
          step: "nfc.inspect",
          detail: "citizen/EstEID PUK probe missing: \(summary)"
        )
      }
      return summary
    }
  }

  private static func estonianContactlessDfddStep(
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> HarnessStepResult {
    recordStep(name: "nfc.dfddAndCerts") {
      try opener.withSession(resetOnExit: true) { channel in
        try HarnessCardActions.readContactlessCertsAndDocumentPresence(
          over: channel,
          credentials: credentials,
          includeEstonianDocumentNumber: true
        )
      }
    }
  }

  private static func travelDocumentStep(
    profile: HarnessCardProfile,
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> HarnessStepResult {
    recordStep(name: "nfc.emrtd") {
      let (document, summary) = try opener.withSession(resetOnExit: true) { channel in
        try HarnessCardActions.readTravelDocumentContactless(
          over: channel,
          credentials: credentials
        )
      }
      try verifyTravelDocumentExpectations(
        profile: profile,
        document: document,
        summary: summary
      )
      return summary.formattedLine()
    }
  }

  private static func verifyTravelDocumentExpectations(
    profile: HarnessCardProfile,
    document: TravelDocumentData,
    summary: HarnessTravelDocumentSummary
  ) throws {
    guard summary.hasMrz, document.faceImage != nil, document.sodBytes != nil else {
      throw HarnessError.stepFailed(
        step: "nfc.emrtd",
        detail: "missing DG1, DG2 portrait, or EF.SOD: \(summary.formattedLine())"
      )
    }
    guard case .verified = document.chipAuthentication else {
      throw HarnessError.stepFailed(
        step: "nfc.emrtd",
        detail: "DG14 Chip Authentication not verified: \(summary.formattedLine())"
      )
    }
    guard document.sodIntegrity?.allMatched == true else {
      throw HarnessError.stepFailed(
        step: "nfc.emrtd",
        detail: "EF.SOD hash verification did not pass: \(summary.formattedLine())"
      )
    }
    if profile == .gemaltoS41V31 {
      guard case .verified = document.activeAuthentication else {
        throw HarnessError.stepFailed(
          step: "nfc.emrtd",
          detail: "DG15 Active Authentication not verified: \(summary.formattedLine())"
        )
      }
    }
    if profile == .thalesS41V40 || profile == .finnishPassport {
      guard document.signatureImage != nil else {
        throw HarnessError.stepFailed(
          step: "nfc.emrtd",
          detail: "DG7 displayed signature missing: \(summary.formattedLine())"
        )
      }
    }
    if profile == .finnishPassport {
      guard document.parsedMrz?.format == .td3 else {
        throw HarnessError.stepFailed(
          step: "nfc.emrtd",
          detail: "expected verified TD3 passport MRZ: \(summary.formattedLine())"
        )
      }
    }
  }

  private static func runPassportContactlessMatrix(
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet
  ) -> [HarnessStepResult] {
    [
      recordStep(name: "nfc.atrClassify") {
        guard let atr = opener.answerToReset, let parsed = AnswerToReset(bytes: atr) else {
          throw HarnessError.stepFailed(step: "nfc.atrClassify", detail: "missing or invalid ATR")
        }
        guard let model = FineidCardModel.classify(answerToReset: parsed) else {
          throw HarnessError.stepFailed(
            step: "nfc.atrClassify",
            detail: "unclassified contactless ATR"
          )
        }
        guard model == .finnishPassport else {
          throw HarnessError.stepFailed(
            step: "nfc.atrClassify",
            detail: "expected finnishPassport, got \(model.displayName)"
          )
        }
        return "model=\(model.displayName)"
      },
      travelDocumentStep(profile: .finnishPassport, opener: opener, credentials: credentials),
    ]
  }

  private static func runOrganizationContactlessMatrix(
    opener: any HarnessSessionOpener,
    credentials: HarnessCredentialSet,
    allowDestructive: Bool
  ) -> [HarnessStepResult] {
    guard allowDestructive else {
      return [
        recordStep(name: "nfc.orgPacePin1") {
          try opener.withSession(resetOnExit: true) { channel in
            let entry = try credentials.requirePin1Entry()
            let opened = try OrganizationCardOpening.pin1(
              over: channel,
              entry.issue().consumeForSingleTransmission(),
              spending: .entered
            )
            let lengths = try opened.operations.readCardPinLengths()
            let state = HarnessCardActions.formatRetry(opened.pinState)
            let numbering = HarnessCardActions.formatNumbering(lengths.numbering)
            return "PACE(PIN1) opened (state=\(state), numbering=\(numbering))"
          }
        }
      ]
    }
    return [
      recordStep(name: "nfc.orgUnblockPin1") {
        try opener.withSession(resetOnExit: true) { channel in
          try HarnessCardActions.unblockOrganizationContactless(
            over: channel,
            role: .pin1,
            credentials: credentials
          )
        }
      },
      recordStep(name: "nfc.orgUnblockPin2") {
        try opener.withSession(resetOnExit: true) { channel in
          try HarnessCardActions.unblockOrganizationContactless(
            over: channel,
            role: .pin2,
            credentials: credentials
          )
        }
      },
      organizationSelfRestoringChangeStep(
        role: .pin1,
        opener: opener,
        credentials: credentials
      ),
      organizationSelfRestoringChangeStep(
        role: .pin2,
        opener: opener,
        credentials: credentials
      ),
    ]
  }
}
