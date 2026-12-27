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
        let key = CardCredentialStore.freshAccount(for: chip)
        #expect(CardCredentialStore.write(libraryDigits, account: key) == errSecSuccess)
        let saved = CardCredentialStore.write(key, account: CardCredentialStore.selectionAccount)
        #expect(saved == errSecSuccess)
      }
    }

    private static func expectNumber(_ actual: CardAccessNumber?, matches digits: String) throws {
      let expected = try #require(CardAccessNumber(digits: digits))
      let matches =
        actual?.refusalFingerprint == expected.refusalFingerprint
      #expect(matches)
    }

    @Test
    @MainActor
    internal func aProvidedNumberNeverPopulatesTheEditor() {
      let model = CardManagementModel(
        transport: .nearField, activationRequired: true,
        cardAccessNumber: CardAccessNumber(digits: Self.libraryDigits),
        activation: nil, activationNeeds: nil, pinLengths: nil)
      #expect(model.cardAccessNumber.isEmpty)
      #expect(model.canContactCard)
    }

    #if os(macOS)
      @Test
      @MainActor
      internal func activationCanReopenOnlyTheVerifiedInsertion() throws {
        let model = CardManagementModel(
          transport: .reader, activationRequired: true, cardAccessNumber: nil,
          activation: nil, activationNeeds: nil, pinLengths: nil)
        let document = DocumentID()
        let number = try #require(CardAccessNumber(digits: Self.offeredDigits))
        model.activationNumber = (document, .init(number))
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

        try Self.expectNumber(CardMaintenance.offeredAccessNumber(nil), matches: Self.libraryDigits)
      }
    #else
      @Test
      internal func aStoredNumberOpensTheCardOnIOS() throws {
        Self.cleanupOpening()
        defer { Self.cleanupOpening() }
        try Self.seedOpening(select: true)

        try Self.expectNumber(CardMaintenance.offeredAccessNumber(nil), matches: Self.libraryDigits)
      }
    #endif

    @Test
    internal func theOperationsOwnNumberComesFirst() throws {
      Self.cleanupOpening()
      defer { Self.cleanupOpening() }
      try Self.seedOpening(select: true)

      let number = try #require(CardAccessNumber(digits: Self.offeredDigits))
      try Self.expectNumber(
        CardMaintenance.offeredAccessNumber(number), matches: Self.offeredDigits)
    }

    @Test
    @MainActor
    internal func replacingAnEditorOfferStopsTheOriginalReset() throws {
      let model = CardManagementModel(
        transport: .nearField, activationRequired: false, cardAccessNumber: nil,
        activation: nil, activationNeeds: nil, pinLengths: nil)
      model.cardAccessNumber = Self.offeredDigits
      let original = try #require(model.currentOffer)
      model.cardAccessNumber = ""
      #expect(model.currentOffer == nil)
      model.cardAccessNumber = Self.offeredDigits
      #expect(model.currentOffer !== original)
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
