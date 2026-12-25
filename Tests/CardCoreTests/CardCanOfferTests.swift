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
  /// Clears the offer, the library entries a test named, and the
  /// stored number.
  private static func cleanup(serials: [String] = []) {
    CardCanOffer.withdraw()
    for serial in serials {
      CardCanOffer.forget(printedSerial: serial)
    }
    CardCredentialStore.delete(account: CardCredentialStore.cardAccessNumberAccount)
  }

  @Test
  internal func pendingOffersStayOnTheirReader() {
    Self.cleanup()
    defer { Self.cleanup() }
    let now = Date()
    let first = ReaderCanOffer(slotName: "First", issued: now)
    let next = ReaderCanOffer(slotName: "First", issued: now)
    let second = ReaderCanOffer(slotName: "Second", issued: now)
    #expect(first.publish(digits: "112233"))
    #expect(ReaderCanOffer.take(slotName: "Second", now: now) == nil)
    #expect(second.publish(digits: "332211"))
    #expect(next.publish(digits: "223344"))
    first.withdraw()
    CardCanOffer.forgetEveryNumber()
    #expect(ReaderCanOffer.take(slotName: "First", now: now) != nil)
    #expect(ReaderCanOffer.take(slotName: "First", now: now) == nil)
    #expect(ReaderCanOffer.take(slotName: "Second", now: now.addingTimeInterval(121)) == nil)
    #expect(second.publish(digits: "332211"))
    CardCanOffer.withdraw()
    #expect(ReaderCanOffer.take(slotName: "Second", now: now) == nil)
  }

  @Test
  internal func offerRoundTrip() {
    Self.cleanup()
    defer { Self.cleanup() }
    #expect(CardCanOffer.offeredDigits() == nil)
    #expect(CardCanOffer.publish(digits: "123677"))
    #expect(CardCanOffer.offeredDigits() == "123677")
    CardCanOffer.withdraw()
    #expect(CardCanOffer.offeredDigits() == nil)
  }

  @Test
  internal func invalidOfferIsRefused() {
    Self.cleanup()
    defer { Self.cleanup() }
    #expect(!CardCanOffer.publish(digits: "12345"))
    #expect(CardCanOffer.offeredDigits() == nil)
  }

  @Test
  internal func libraryAccountNamesThePrintedSerial() {
    #expect(
      CardCanOffer.libraryAccount(printedSerial: "HA2167943")
        == "refineid-card-ha2167943-can")
  }

  #if !os(macOS)
    /// iOS tries the one stored number: the offer and the library are
    /// macOS-handoff state the iOS branch ignores.
    @Test
    internal func candidatesHoldOnlyTheStoredNumber() {
      Self.cleanup(serials: ["AA0000001", "BB0000002"])
      defer { Self.cleanup(serials: ["AA0000001", "BB0000002"]) }
      #expect(CardCredentialStore.save(cardAccessNumber: "111111") == errSecSuccess)
      #expect(CardCanOffer.publish(digits: "222222"))
      CardCanOffer.remember(digits: "222222", printedSerial: "AA0000001")
      CardCanOffer.remember(digits: "333333", printedSerial: "BB0000002")

      let candidates = CardCredentialStore.cardAccessNumberCandidates()
      #expect(candidates.count == 1)
      let expected = CardAccessNumber(digits: "111111")
      let matches =
        candidates.first?.number.derivedPasswordKeyStore().bytes
        == expected?.derivedPasswordKeyStore().bytes
      #expect(matches)
    }
  #endif

  #if !os(macOS)
    /// Without a stored number there is nothing to try: the offer and
    /// the library alone open no card.
    @Test
    internal func candidatesAreEmptyWithoutAStoredNumber() {
      Self.cleanup(serials: ["BD0000001"])
      defer { Self.cleanup(serials: ["BD0000001"]) }
      #expect(CardCanOffer.publish(digits: "222222"))
      CardCanOffer.remember(digits: "333333", printedSerial: "BD0000001")

      #expect(CardCredentialStore.cardAccessNumberCandidates().isEmpty)
    }
  #endif

  #if !os(macOS)
    /// Forgetting wipes the stored number but keeps the refusal marker,
    /// the offer, and the library: those are handoff state, not stored
    /// numbers.
    @Test
    internal func refusalWipesTheStoredNumberButKeepsMarkerOfferAndLibrary() {
      Self.cleanup(serials: ["AA0000001", "BB0000002"])
      defer { Self.cleanup(serials: ["AA0000001", "BB0000002"]) }
      #expect(CardCredentialStore.save(cardAccessNumber: "111111") == errSecSuccess)
      #expect(CardCanOffer.publish(digits: "222222"))
      CardCanOffer.remember(digits: "222222", printedSerial: "AA0000001")
      CardCanOffer.remember(digits: "333333", printedSerial: "BB0000002")
      CardCanOffer.recordRefusal()

      CardCredentialStore.forgetEveryCardAccessNumber()

      #expect(!CardCredentialStore.hasStoredNumbers())
      #expect(CardCanOffer.refusalRecorded())
      #expect(CardCanOffer.offeredDigits() == "222222")
      #expect(CardCanOffer.storedSerials().count == 2)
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
  internal func publishClearsAStandingRefusal() {
    Self.cleanup()
    defer { Self.cleanup() }
    CardCanOffer.recordRefusal()
    #expect(CardCanOffer.publish(digits: "123677"))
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
  internal func libraryListsOnlyLibraryAccounts() {
    Self.cleanup(serials: ["CC0000001"])
    defer { Self.cleanup(serials: ["CC0000001"]) }
    #expect(CardCanOffer.publish(digits: "123677"))
    CardCanOffer.remember(digits: "444444", printedSerial: "CC0000001")

    #expect(
      CardCanOffer.libraryAccounts() == [
        CardCanOffer.libraryAccount(printedSerial: "CC0000001")
      ])
  }
}
