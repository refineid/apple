// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security
import Testing

@testable import CardCore
@testable import RefineIDTestHost

/// The card access number an app-side operation opens a contactless
/// citizen card with, and the pre-PACE status-word classification.
@Suite(.serialized)
internal struct CardCanOfferOpeningTests {
  #if FEATURE_CONTACTLESS
    /// A fictitious card access number.
    private static let libraryDigits = "246813"

    /// A fictitious number the operation offers itself.
    private static let offeredDigits = "135792"

    private static func cleanupOpening() {
      CardCanOffer.withdraw()
      CardCanOffer.forgetEveryNumber()
      CardCredentialStore.forgetSelectedNumber()
    }

    private static func seedOpening(select: Bool) throws {
      let chip = try #require(ChipSerial(value: "ZZ0000009"))
      let account = CardCanOffer.libraryAccount(chip: chip)
      let shared = CardCredentialStore.writeShared(libraryDigits, account: account)
      #expect(shared == errSecSuccess)
      if select {
        let key = CardCredentialStore.personalPrefix + PersonalCardAccessNumber.account(for: chip)
        #expect(CardCredentialStore.write(libraryDigits, account: key) == errSecSuccess)
        let saved = CardCredentialStore.write(key, account: CardCredentialStore.selectionAccount)
        #expect(saved == errSecSuccess)
      }
    }

    @Test
    @MainActor
    internal func aProvidedNumberNeverPopulatesTheEditor() {
      let model = CardManagementModel(
        transport: .nearField, activationRequired: true, cardAccessNumber: Self.libraryDigits,
        activation: nil, activationNeeds: nil, pinLengths: nil)
      #expect(model.cardAccessNumber.isEmpty)
      #expect(model.canContactCard)
    }

    #if os(macOS)
      @Test
      @MainActor
      internal func activationCanReopenOnlyTheVerifiedInsertion() {
        let model = CardManagementModel(
          transport: .reader, activationRequired: true, cardAccessNumber: "",
          activation: nil, activationNeeds: nil, pinLengths: nil)
        let document = DocumentID()
        model.activationNumber = (document, Self.offeredDigits)
        #expect(model.readerNumber(for: document) != nil)
        #expect(model.readerNumber(for: DocumentID()) == nil)
        model.cardRemoved()
        #expect(model.readerNumber(for: document) == nil)
      }

      @Test
      internal func aNumberOnlyInTheDriversLibraryOpensTheCard() throws {
        Self.cleanupOpening()
        defer { Self.cleanupOpening() }
        try Self.seedOpening(select: false)

        #expect(CardMaintenance.offeredAccessNumber(nil)?.digits == Self.libraryDigits)
      }
    #else
      @Test
      internal func aStoredNumberOpensTheCardOnIOS() throws {
        Self.cleanupOpening()
        defer { Self.cleanupOpening() }
        try Self.seedOpening(select: true)

        let actual = CardMaintenance.offeredAccessNumber(nil)?.number
        let expected = CardAccessNumber(digits: Self.libraryDigits)
        let matches =
          actual?.derivedPasswordKeyStore().bytes
          == expected?.derivedPasswordKeyStore().bytes
        #expect(matches)
      }
    #endif

    @Test
    internal func theOperationsOwnNumberComesFirst() throws {
      Self.cleanupOpening()
      defer { Self.cleanupOpening() }
      try Self.seedOpening(select: true)

      #expect(
        CardMaintenance.offeredAccessNumber(Self.offeredDigits)?.digits == Self.offeredDigits)
    }
  #endif

  @Test
  internal func aCitizenRefusalBeforePaceIsNotAnOrganizationCard() {
    // A citizen card on an antenna refuses the application with 6982,
    // which opens with the card access number; only 6985 takes a PIN.
    #expect(
      !CardOperationError.refusesBeforePace(
        CardOperationError.selectRejected(.securityNotSatisfied)))
    #expect(
      CardOperationError.refusesBeforePace(
        CardOperationError.selectRejected(.conditionsNotSatisfied)))
  }
}
