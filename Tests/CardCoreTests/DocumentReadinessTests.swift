// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct DocumentReadinessTests {
  @Test
  internal func eligibilityUsesOnlyTheRequiredCounter() throws {
    let inventory = try DocumentFixture.certificates()
    let usable = try DocumentFixture.remaining(RetryFloor.minimumAttemptsToProceed)
    let refused: [RetryProbeOutcome] = [
      .invalidated, .locked, .noInformation, .other(0),
      try DocumentFixture.remaining(0),
      try DocumentFixture.remaining(RetryCount.lowAttemptCeiling),
      try DocumentFixture.remaining(RetryCount.maximumPlausible),
    ]
    for outcome in refused {
      let signOnly = try #require(
        DocumentFixture(
          certificates: inventory,
          status: DocumentFixture.status(pin1: outcome, pin2: usable)
        ).source)
      #expect(signOnly.maintenance == .managePins)
      #expect(!signOnly.readiness.canAuthenticate)
      #expect(signOnly.readiness.canSign)
      let authOnly = try #require(
        DocumentFixture(
          certificates: inventory,
          status: DocumentFixture.status(pin1: usable, pin2: outcome)
        ).source)
      #expect(authOnly.readiness.canAuthenticate)
      #expect(!authOnly.readiness.canSign)
    }
  }

  @Test
  internal func onlyEligibleLeavesSurviveEveryCombinationOfRetryCounters() throws {
    let inventory = try DocumentFixture.certificates()
    let counters = UInt8.zero...RetryCount.maximumPlausible
    let allowed = RetryFloor.minimumAttemptsToProceed...RetryCount.pristineAllowance
    for first in counters {
      for second in counters {
        let status = try DocumentFixture.status(
          pin1: DocumentFixture.remaining(first), pin2: DocumentFixture.remaining(second))
        let source = try #require(DocumentFixture(certificates: inventory, status: status).source)
        #expect(source.canRequestLocalSignature == allowed.contains(second))
        let eligible = source.readiness.eligibleCertificates
        #expect(source.certificates == inventory)
        #expect(eligible?.auth == (allowed.contains(first) ? inventory.auth : nil))
        #expect((eligible?.signing ?? []) == (allowed.contains(second) ? inventory.signing : []))
        #expect(!source.readiness.canActivate)
      }
    }
  }

  @Test
  internal func incompleteProbesDoNotInventHealthOrBlockAnIndependentKey() throws {
    let usable = try DocumentFixture.remaining(RetryCount.pristineAllowance)
    let partial = DocumentFixture.status(pin1: .verified, pin2: usable)
    #expect(partial.pin1Remaining == nil)
    #expect(partial.pukRemaining == nil)
    #expect(partial.severity == nil)
    let inventory = try DocumentFixture.certificates()
    let source = try #require(DocumentFixture(certificates: inventory, status: partial).source)
    #expect(source.readiness.canAuthenticate)
    #expect(source.readiness.canSign)
    let missing = try #require(DocumentFixture(certificates: inventory, status: nil).source)
    #expect(!missing.readiness.canAuthenticate)
    #expect(!missing.readiness.canSign)
  }

  @Test
  internal func localHealthUsesTheProfileLimitAndTreatsLockedAsZero() throws {
    let full = try DocumentFixture.remaining(RetryCount.pristineAllowance)
    let reduced = try DocumentFixture.remaining(RetryFloor.minimumAttemptsToProceed)
    #expect(DocumentFixture.status(pin1: full, pin2: full, puk: full).severity == .pristine)
    #expect(DocumentFixture.status(pin1: full, pin2: reduced, puk: full).severity == .warning)
    let blocked = DocumentFixture.status(pin1: .locked, pin2: full, puk: full)
    #expect(blocked.pin1Remaining?.isBlocked == true)
    #expect(blocked.severity == .critical)
    let impossible = try DocumentFixture.remaining(RetryCount.maximumPlausible)
    #expect(DocumentFixture.status(pin1: impossible, pin2: full, puk: full).severity == nil)
  }

  @Test
  internal func estonianInitialPin2AndProfileMismatchFailClosed() throws {
    let inventory = try DocumentFixture.certificates()
    let allowance = RetryCount.estonianPristineAllowance
    let full = try DocumentFixture.remaining(allowance)
    let status = PinStatus(
      report: CredentialProbeReport(
        pin1: full, pin2: full, puk: full, numbering: .estonian2025,
        pin2ChangeRecord: .unchanged))
    #expect(status.severity == .pristine)
    #expect(status.pin2RequiresChange)
    let estonian = try #require(
      DocumentFixture(
        certificates: inventory, status: status, kind: .estonianId2025, activation: .undecided
      ).source)
    #expect(estonian.readiness.canAuthenticate)
    #expect(!estonian.readiness.canSign)
    let mismatch = try #require(DocumentFixture(certificates: inventory, status: status).source)
    #expect(!mismatch.readiness.canAuthenticate)
    #expect(!mismatch.readiness.canSign)
  }

  @Test
  internal func unreadableChangeRecordCannotEnableEstonian2025Signing() throws {
    let inventory = try DocumentFixture.certificates()
    let usable = try DocumentFixture.remaining(RetryCount.estonianPristineAllowance)
    for record in [PinChangeRecord.changed, .unchanged, .unreadable] {
      let report = CredentialProbeReport(
        pin1: usable, pin2: usable, puk: .noInformation, numbering: .estonian2025,
        pin2ChangeRecord: record)
      let status = PinStatus(report: report)
      let source = try #require(
        DocumentFixture(certificates: inventory, status: status, kind: .estonianId2025).source)
      #expect(source.readiness.canAuthenticate)
      #expect(source.readiness.canSign == (record == .changed))
      #expect(source.canRequestLocalSignature == (record == .changed))
      #expect(status.pin2RequiresChange == (record == .unchanged))
      let other = try #require(
        DocumentFixture(certificates: inventory, status: status, kind: .estonianId2018).source)
      #expect(!other.readiness.canAuthenticate)
      #expect(!other.readiness.canSign)
    }
  }

  @Test
  internal func aSharedRetryLimitCannotEstablishTheCardProfile() throws {
    let inventory = try DocumentFixture.certificates()
    let status = DocumentFixture.status(pin1: .verified, pin2: .verified)
    let organization = try #require(
      DocumentFixture(
        certificates: inventory, status: status, kind: .finnishOrganizationV50
      ).source)
    #expect(!organization.readiness.canAuthenticate)
    #expect(!organization.readiness.canSign)
  }

  @Test
  internal func setupCannotExposeReadableLeavesForUse() throws {
    let inventory = try DocumentFixture.certificates()
    let status = DocumentFixture.status(pin1: .verified, pin2: .verified)
    for activation in [ActivationReadiness.ready, .undecided, .alreadyActivated] {
      let source = try #require(
        DocumentFixture(
          certificates: inventory, status: status, lifecycle: .awaitingActivation,
          activation: activation
        ).source)
      #expect(!source.canRequestLocalSignature)
      #expect(source.maintenance == (activation == .ready ? .activate : nil))
      #expect(source.readiness.canActivate == (activation == .ready))
      #expect(source.certificates == nil)
      #expect(source.readiness.eligibleCertificates == nil)
      #expect(!source.readiness.canAuthenticate)
      #expect(!source.readiness.canSign)
    }
    let unknown = try #require(
      DocumentFixture(certificates: inventory, status: status, activation: .undecided).source)
    #expect(unknown.maintenance == nil)
    #expect(unknown.certificates == nil)
    #expect(!unknown.readiness.canAuthenticate)
    #expect(!unknown.readiness.canSign)
    let sealed = try #require(
      DocumentFixture(
        certificates: inventory, status: status, lifecycle: .awaitingCan(refused: true)
      ).source)
    #expect(sealed.certificates == nil)
    #expect(!sealed.readiness.canAuthenticate)
    #expect(!sealed.readiness.canSign)
    #expect(!sealed.readiness.canActivate)
  }

  @Test
  internal func eachOperationNeedsItsOwnCurrentLeaf() throws {
    let inventory = try DocumentFixture.certificates()
    let status = DocumentFixture.status(pin1: .verified, pin2: .verified)
    let expired = try #require(
      DocumentFixture(certificates: inventory, status: status, date: .distantFuture).source)
    #expect(expired.readiness.eligibleCertificates == nil)
    #expect(!expired.readiness.canAuthenticate)
    #expect(!expired.readiness.canSign)
    #expect(!expired.canRequestLocalSignature)
    let signOnly = try #require(
      DocumentFixture(
        certificates: DocumentCertificates(auth: nil, signing: inventory.signing), status: status
      ).source)
    #expect(!signOnly.readiness.canAuthenticate)
    #expect(signOnly.readiness.canSign)
    let authOnly = try #require(
      DocumentFixture(
        certificates: DocumentCertificates(auth: inventory.auth, signing: []), status: status
      ).source)
    #expect(authOnly.readiness.canAuthenticate)
    #expect(!authOnly.readiness.canSign)
    #expect(authOnly.canRequestLocalSignature)
  }
}
