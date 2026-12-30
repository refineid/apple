// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Only status probes and credential attributes are permitted in these scripts.
@Suite
internal struct CertificatePublicationTests {
  private typealias Fixture = EstonianEidTestFixture

  private static func presetLeaf() throws -> Data {
    // Exercise validity parsing on a synthetic leaf. No trust evaluation here.
    var leaf = try MockCardCertificate.makeCertificate()
    let date = try #require(leaf.range(of: Data("20250101000000Z".utf8)))
    leaf.replaceSubrange(date, with: Data("20260201000000Z".utf8))
    return leaf
  }

  private static func counter(
    _ role: CredentialRole,
    numbering: CredentialReferenceSet,
    status: StatusWord
  ) -> (CommandApdu, ResponseApdu) {
    (
      CommandApdu.readRetryCounter(role: role, references: numbering),
      ResponseApdu.status(status)
    )
  }

  private static func attributes(
    _ role: CredentialRole,
    numbering: CredentialReferenceSet,
    record: PinChangeRecord
  ) -> (CommandApdu, ResponseApdu) {
    let payload =
      record == .unreadable ? Data() : Fixture.pinChangedFlagResponse(changed: record == .changed)
    return (
      CommandApdu.readCredentialAttributes(role: role, references: numbering),
      ResponseApdu(payload: payload, statusWord: .success)
    )
  }

  private static func citizen(
    key: CardSigningKey,
    leaf: Data,
    first: (StatusWord, PinChangeRecord),
    second: (StatusWord, PinChangeRecord)
  ) throws -> CertificatePublication {
    let channel = TypedScriptedChannel(exchanges: [
      counter(.pin1, numbering: .citizen, status: first.0),
      attributes(.pin1, numbering: .citizen, record: first.1),
      counter(.pin2, numbering: .citizen, status: second.0),
      attributes(.pin2, numbering: .citizen, record: second.1),
    ])
    let operations = CardOperations(channel: channel, numbering: .citizen)
    let decision = try operations.certificatePublication(for: key, authenticationCertificate: leaf)
    if decision != .ready, key == .qualifiedSignature {
      #expect(operations.readSigningCertificateForActivatedCard() == nil)
    }
    #expect(channel.isExhausted)
    return decision
  }

  @Test(arguments: [CardSigningKey.authentication, .qualifiedSignature])
  internal func activationMustFinishForBothPins(_ key: CardSigningKey) throws {
    let leaf = try Self.presetLeaf()
    let full = try Fixture.remaining(RetryCount.pristineAllowance)
    for first in [PinChangeRecord.unchanged, .changed] {
      let decision = try Self.citizen(
        key: key, leaf: leaf, first: (full, first), second: (full, .unchanged))
      #expect(
        decision
          == .activationRequired(
            .citizen(.presetActivationPin),
            CardActivationNeeds(pin1: first == .unchanged, pin2: true)))
    }
    let onlySecondSet = try Self.citizen(
      key: key, leaf: leaf, first: (full, .unchanged), second: (full, .changed))
    #expect(
      onlySecondSet
        == .activationRequired(
          .citizen(.presetActivationPin), CardActivationNeeds(pin1: true, pin2: false)))
    let unknown = try Self.citizen(
      key: key, leaf: leaf, first: (full, .changed), second: (full, .unreadable))
    #expect(unknown == .unavailable)
    let active = try Self.citizen(
      key: key, leaf: leaf, first: (full, .changed), second: (full, .changed))
    #expect(active == .ready)
  }

  @Test("The reader fallback releases the holder certificate only after both PINs are activated")
  internal func readerHolderRequiresActivation() throws {
    let leaf = try Self.presetLeaf()
    let full = try Fixture.remaining(RetryCount.pristineAllowance)
    for record in [PinChangeRecord.unchanged, .unreadable, .changed] {
      let channel = TypedScriptedChannel(exchanges: [
        Self.counter(.pin1, numbering: .citizen, status: full),
        Self.attributes(.pin1, numbering: .citizen, record: .changed),
        Self.counter(.pin2, numbering: .citizen, status: full),
        Self.attributes(.pin2, numbering: .citizen, record: record),
      ])
      let operations = CardOperations(channel: channel, numbering: .citizen)
      #expect(operations.canPublishCertificate(.authentication, leaf: leaf) == (record == .changed))
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func organizationSetupChecksBothPinsEvenAfterOpeningTheChannel() throws {
    for record in [PinChangeRecord.unchanged, .changed] {
      let channel = TypedScriptedChannel(exchanges: [
        Self.counter(.pin1, numbering: .organization, status: .success),
        Self.attributes(.pin1, numbering: .organization, record: .changed),
        Self.counter(.pin2, numbering: .organization, status: .success),
        Self.attributes(.pin2, numbering: .organization, record: record),
      ])
      let operations = CardOperations(channel: channel, openedWith: .pin1)
      let result = try operations.certificatePublication(
        for: .authentication, authenticationCertificate: nil)
      if record == .changed {
        #expect(result == .ready)
      } else {
        let needs = CardActivationNeeds(pin1: false, pin2: true)
        #expect(result == .activationRequired(.organization, needs))
        #expect(throws: ActivationGateError.unconfirmed) {
          try operations.requireActivatedCard()
        }
        #expect(operations.readSigningCertificateForActivatedCard() == nil)
      }
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func legacyCounterEvidenceIsSchemeSpecific() throws {
    let leaf = try MockCardCertificate.makeCertificate()
    let full = try Fixture.remaining(RetryCount.pristineAllowance)
    let usable = try Self.citizen(
      key: .authentication, leaf: leaf, first: (full, .unreadable), second: (full, .unreadable))
    #expect(usable == .ready)
    let impossible = try Fixture.remaining(RetryCount.pristineAllowance + 1)
    let refused = try Self.citizen(
      key: .authentication, leaf: leaf, first: (full, .unreadable),
      second: (impossible, .unreadable))
    #expect(refused == .unavailable)
    let factory = try Self.citizen(
      key: .authentication, leaf: leaf, first: (.authenticationBlocked, .unreadable),
      second: (full, .unreadable))
    #expect(
      factory
        == .activationRequired(
          .citizen(.activationCodeIsPuk), CardActivationNeeds(pin1: true, pin2: false)))
  }

  @Test
  internal func exhaustedOrLastAttemptAffectsOnlyTheActivatedKey() throws {
    let leaf = try Self.presetLeaf()
    for unsafe in [
      StatusWord.authenticationBlocked, .referenceDataInvalidated, .authenticationFailed,
      try Fixture.remaining(RetryCount.lowAttemptCeiling),
    ] {
      let authentication = try Self.citizen(
        key: .authentication, leaf: leaf, first: (unsafe, .changed), second: (.success, .changed))
      #expect(authentication == .unavailable)
      let signing = try Self.citizen(
        key: .qualifiedSignature, leaf: leaf, first: (unsafe, .changed),
        second: (.success, .changed))
      #expect(signing == .ready)
      let refused = try Self.citizen(
        key: .qualifiedSignature, leaf: leaf, first: (.success, .changed),
        second: (unsafe, .changed))
      #expect(refused == .unavailable)
    }
  }

  @Test
  internal func channelRefusalStopsEvenLegacyDiscovery() throws {
    let leaf = try MockCardCertificate.makeCertificate()
    for status in [
      StatusWord.securityNotSatisfied, .smDataObjectsIncorrect, .staleSecureChannel,
    ] {
      let channel = TypedScriptedChannel(exchanges: [
        Self.counter(.pin1, numbering: .citizen, status: .success),
        (
          CommandApdu.readCredentialAttributes(role: .pin1, references: .citizen),
          ResponseApdu.status(status)
        ),
      ])
      let operations = CardOperations(channel: channel, numbering: .citizen)
      #expect(!operations.canPublishCertificate(.authentication, leaf: leaf))
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func unknownSchemeOrRetryStateDoesNotOfferActivation() throws {
    let leaf = try Self.presetLeaf()
    let channel = TypedScriptedChannel(exchanges: [
      Self.counter(.pin1, numbering: .citizen, status: .securityNotSatisfied)
    ])
    let operations = CardOperations(channel: channel, numbering: .citizen)
    let invalid = try operations.certificatePublication(
      for: .authentication, authenticationCertificate: Data())
    #expect(invalid == .unavailable)
    #expect(!channel.isExhausted)
    let refused = try operations.certificatePublication(
      for: .authentication, authenticationCertificate: leaf)
    #expect(refused == .unavailable)
    #expect(channel.isExhausted)
  }

  @Test
  internal func estonianFirstUseRestrictionIsSigningOnly() throws {
    for record in [PinChangeRecord.unreadable, .unchanged, .changed] {
      var script = [
        Self.counter(.pin1, numbering: .estonian2025, status: .success),
        Self.attributes(.pin2, numbering: .estonian2025, record: record),
      ]
      if record == .changed {
        script.append(Self.counter(.pin2, numbering: .estonian2025, status: .success))
      }
      let channel = TypedScriptedChannel(exchanges: script)
      let operations = CardOperations(channel: channel, numbering: .estonian2025)
      let auth = try operations.certificatePublication(
        for: .authentication, authenticationCertificate: nil)
      #expect(auth == .ready)
      let signing = try operations.certificatePublication(
        for: .qualifiedSignature, authenticationCertificate: nil)
      #expect(signing == (record == .changed ? .ready : .unavailable))
      #expect(channel.isExhausted)
    }
  }
}
