// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security
import Testing

@testable import CardCore

/// The keychain card-number handoff: one active offer plus a
/// per-card library, machine use only.
@Suite(.serialized)
internal struct CardCanOfferTests {
  /// Distinct virtual reader submissions for replacement and expiry.
  private static let firstNumber = "112233"
  private static let secondNumber = "332211"
  private static let replacementNumber = "223344"

  private static func cleanup() {
    CardCanOffer.withdraw()
    CardCanOffer.forgetEveryNumber()
    CardCredentialStore.forgetSelectedNumber()
  }

  private static func library(_ digits: String, chip value: String) throws {
    let chip = try #require(ChipSerial(value: value))
    let account = CardCanOffer.libraryAccount(chip: chip)
    let status = CardCredentialStore.writeShared(digits, account: account)
    #expect(status == errSecSuccess)
  }

  private static func selectFixture() throws {
    let chip = try #require(ChipSerial(value: "fixture"))
    let account = CardCredentialStore.freshAccount(for: chip)
    #expect(CardCredentialStore.write(Self.firstNumber, account: account) == errSecSuccess)
    let selected = CardCredentialStore.write(
      account, account: CardCredentialStore.selectionAccount)
    #expect(selected == errSecSuccess)
  }

  private static func fixtureIdentity(_ serial: String) throws -> PrimedIdentity {
    let chip = try #require(ChipSerial(value: serial))
    return try #require(
      PrimedIdentity(
        can: Self.firstNumber, certificate: Data([1]), issuer: nil, chipSerial: chip,
        activationCheck: .passed))
  }

  @Test
  internal func failedSelectionPreservesTheExistingPrime() throws {
    let lookup = try #require(PrimeLookupIdentifier(answerToReset: Data("rollback".utf8)))
    defer { PrimeStore.forget(lookupID: lookup) }
    let old = try Self.fixtureIdentity("old")
    let replacement = try Self.fixtureIdentity("replacement")
    #expect(PrimeStore.store(old, forLookup: lookup) == errSecSuccess)
    let status = PrimeStore.storeSelecting(replacement, forLookup: lookup) { _ in
      let unchanged = PrimeStore.read(lookupID: lookup)?.chipSerial == old.chipSerial
      #expect(unchanged)
      return errSecNotAvailable
    }
    #expect(status == errSecNotAvailable)
    let preserved = PrimeStore.read(lookupID: lookup)?.chipSerial == old.chipSerial
    #expect(preserved)
  }

  @Test
  internal func interruptedReplacementKeepsTheSelectedGeneration() throws {
    Self.cleanup()
    let lookup = try #require(PrimeLookupIdentifier(answerToReset: Data("generation".utf8)))
    let identity = try Self.fixtureIdentity("same-chip")
    defer {
      PrimeStore.forget(serial: identity.chipSerial)
      Self.cleanup()
    }
    let status = PrimeStore.storeSelecting(identity, forLookup: lookup) { account in
      let written = CardCredentialStore.write(identity.can, account: account)
      guard written == errSecSuccess else { return written }
      return CardCredentialStore.write(account, account: CardCredentialStore.selectionAccount)
    }
    #expect(status == errSecSuccess)
    let original = CardCredentialStore.selectedAccount
    let replacement = PrimeStore.storeSelecting(identity, forLookup: lookup) { account in
      #expect(account != original)
      #expect(PrimeStore.selectedContactless(lookupID: lookup) != nil)
      return errSecNotAvailable
    }
    #expect(replacement == errSecNotAvailable)
    #expect(PrimeStore.selectedContactless(lookupID: lookup) != nil)
    #expect(CardCredentialStore.selectedAccount == original)
    CardCredentialStore.forgetSelectedNumber()
    #expect(PrimeStore.selectedContactless(lookupID: lookup) == nil)
  }

  @Test
  internal func ambiguousSubmissionsDoNotBlockTheNextRetap() {
    Self.cleanup()
    defer { Self.cleanup() }
    let slot = "Ambiguous"
    let prefix = "refineid-reader-pipe-" + Data(slot.utf8).base64EncodedString() + ":"
    for _ in 0..<2 {
      let key = prefix + "0:" + UUID().uuidString
      #expect(ReaderCanOffer.storeKey("synthetic", account: key))
    }
    #expect(ReaderCanOffer.candidates(slotName: slot).isEmpty)
    #expect(CardCanOffer.accounts(prefix: prefix, suffix: "").isEmpty)
  }

  @Test
  internal func aPendingOfferCannotOutliveItsPublisher() throws {
    Self.cleanup()
    defer { Self.cleanup() }
    let now = Date()
    do {
      let offer = ReaderCanOffer(slotName: "Transient", issued: now)
      let entry = try #require(CardAccessNumber(digits: Self.firstNumber))
      #expect(offer.publish(entry))
    }
    #expect(ReaderCanOffer.take(slotName: "Transient", now: now) == nil)
  }

  @Test
  internal func pendingOffersStayOnTheirReader() throws {
    Self.cleanup()
    defer { Self.cleanup() }
    let now = Date()
    let first = ReaderCanOffer(slotName: "First", issued: now)
    let next = ReaderCanOffer(slotName: "First", issued: now)
    let second = ReaderCanOffer(slotName: "Second", issued: now)
    let original = try #require(CardAccessNumber(digits: Self.firstNumber))
    let other = try #require(CardAccessNumber(digits: Self.secondNumber))
    let replacement = try #require(CardAccessNumber(digits: Self.replacementNumber))
    #expect(first.publish(original))
    #expect(ReaderCanOffer.take(slotName: "Second", now: now) == nil)
    #expect(second.publish(other))
    #expect(next.publish(replacement))
    first.withdraw()
    CardCanOffer.forgetEveryNumber()
    let taken = ReaderCanOffer.take(slotName: "First", now: now)
    let matchesReplacement =
      taken?.number.refusalFingerprint == replacement.refusalFingerprint
    #expect(matchesReplacement)
    #expect(original.refusalFingerprint != replacement.refusalFingerprint)
    #expect(Mirror(reflecting: replacement.refusalFingerprint).children.isEmpty)
    let token = taken.map { candidate in
      CardTokenNamespace.tokenPrefix + ActivationTokenIdentity.instanceID(for: candidate.submission)
    }
    #expect(token == next.activationTokenID)
    #expect(token != first.activationTokenID)
    #expect(ReaderCanOffer.take(slotName: "First", now: now) == nil)
    #expect(ReaderCanOffer.take(slotName: "Second", now: now.addingTimeInterval(121)) == nil)
    #expect(second.publish(other))
    CardCanOffer.withdraw()
    #expect(ReaderCanOffer.take(slotName: "Second", now: now) == nil)
  }

  #if os(macOS)
    @Test
    internal func selectionAndDuplicateLibraryEntriesProduceOneCandidate() throws {
      Self.cleanup()
      defer { Self.cleanup() }
      try Self.selectFixture()
      try Self.library(Self.firstNumber, chip: "selected")
      try Self.library(Self.secondNumber, chip: "other")
      try Self.library(Self.secondNumber, chip: "same-number")
      let original = try #require(CardAccessNumber(digits: Self.firstNumber))
      let other = try #require(CardAccessNumber(digits: Self.secondNumber))
      let candidates = CardCredentialStore.cardAccessNumberCandidates()
      let matches =
        candidates.map(\.number.refusalFingerprint)
        == [original.refusalFingerprint, other.refusalFingerprint]
      #expect(matches)
    }
  #endif

  @Test
  internal func unboundEntriesAreIgnoredUntilExplicitCleanup() {
    Self.cleanup()
    defer { Self.cleanup() }
    let old = CardCredentialStore.cardAccessNumberAccount
    let printed = "refineid-card-legacy-can"
    #expect(CardCredentialStore.write("123677", account: old) == errSecSuccess)
    #expect(CardCredentialStore.writeShared("123677", account: printed) == errSecSuccess)
    #expect(!CardCredentialStore.contents().hasCardAccessNumber)
    #expect(CardCredentialStore.cardAccessNumberCandidates().isEmpty)
    #expect(CardCredentialStore.exists(account: old))
    Self.cleanup()
    #expect(!CardCredentialStore.exists(account: old))
    #expect(!CardCredentialStore.existsShared(account: printed))
  }

  @Test
  internal func incompleteEntryCannotBecomeAnOffer() {
    let incomplete = String(Self.firstNumber.dropLast())
    let entry = CardAccessNumber(digits: incomplete)
    #expect(entry == nil)
  }

  #if !os(macOS)
    /// iOS tries the one stored number: the offer and the library are
    /// macOS-handoff state the iOS branch ignores.
    @Test
    internal func candidatesHoldOnlyTheStoredNumber() throws {
      Self.cleanup()
      defer { Self.cleanup() }
      try Self.selectFixture()
      let match = try Self.fixtureIdentity("fixture")
      let unrelated = try Self.fixtureIdentity("other-chip")
      #expect(CardCredentialStore.isSelected(match))
      #expect(!CardCredentialStore.isSelected(unrelated))
      try Self.library(Self.replacementNumber, chip: "AA0000001")
      try Self.library(Self.secondNumber, chip: "BB0000002")

      let candidates = CardCredentialStore.cardAccessNumberCandidates()
      #expect(candidates.count == 1)
      let expected = CardAccessNumber(digits: Self.firstNumber)
      let matches =
        candidates.first?.number.refusalFingerprint == expected?.refusalFingerprint
      #expect(matches)
    }

    /// Without a stored number there is nothing to try: the offer and
    /// the library alone open no card.
    @Test
    internal func candidatesAreEmptyWithoutAStoredNumber() throws {
      Self.cleanup()
      defer { Self.cleanup() }
      try Self.library(Self.secondNumber, chip: "BD0000001")

      #expect(CardCredentialStore.cardAccessNumberCandidates().isEmpty)
    }

    /// Forgetting wipes the stored number but keeps the refusal marker,
    /// the offer, and the library: those are handoff state, not stored
    /// numbers.
    @Test
    internal func refusalWipesTheStoredNumberButKeepsMarkerAndLibrary() throws {
      Self.cleanup()
      defer { Self.cleanup() }
      try Self.selectFixture()
      let match = try Self.fixtureIdentity("fixture")
      let unrelated = try Self.fixtureIdentity("other-chip")
      #expect(CardCredentialStore.isSelected(match))
      #expect(!CardCredentialStore.isSelected(unrelated))
      try Self.library(Self.replacementNumber, chip: "AA0000001")
      try Self.library(Self.secondNumber, chip: "BB0000002")
      CardCanOffer.recordRefusal()

      CardCredentialStore.forgetEveryCardAccessNumber()

      #expect(!CardCredentialStore.hasStoredNumbers())
      #expect(CardCanOffer.refusalRecorded())
      #expect(CardCanOffer.libraryAccounts().count == 2)
    }
  #endif

  @Test
  internal func refusalMarkerRoundTrip() {
    Self.cleanup()
    defer { Self.cleanup() }
    #expect(!CardCanOffer.refusalRecorded())
    CardCanOffer.recordRefusal()
    #expect(CardCanOffer.refusalRecorded())
    CardCanOffer.clearRefusal()
    #expect(!CardCanOffer.refusalRecorded())
  }

  @Test
  internal func accessGroupIsOnlySetWhenShared() {
    let ungrouped = CardCredentialStore.query(account: "refineid-offer-can", accessGroup: nil)
    #expect(ungrouped[kSecAttrAccessGroup as String] == nil)
    #expect(
      ungrouped[kSecUseDataProtectionKeychain as String] as? Bool
        == KeychainPlatform.usesDataProtection)
    let grouped = CardCredentialStore.query(
      account: "refineid-offer-can", accessGroup: "GRP.fi.refineid.ReFineID")
    #expect(
      grouped[kSecAttrAccessGroup as String] as? String == "GRP.fi.refineid.ReFineID")
    #expect(grouped[kSecUseDataProtectionKeychain as String] as? Bool == true)
  }

  @Test
  internal func libraryListsOnlyLibraryAccounts() throws {
    Self.cleanup()
    defer { Self.cleanup() }
    let chip = try #require(ChipSerial(value: "CC0000001"))
    try Self.library("444444", chip: "CC0000001")

    #expect(
      CardCanOffer.libraryAccounts() == [
        CardCanOffer.libraryAccount(chip: chip)
      ])
  }
}
