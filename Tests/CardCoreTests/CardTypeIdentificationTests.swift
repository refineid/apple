// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Names cards from their answers to reset, pre-issuing data, and contactless
/// Answer-To-Select frames.
@Suite
internal struct CardTypeIdentificationTests {
  /// Documented, contact interface: Thales MultiApp v5.0 rev 1.0.
  private static let thalesContact = Data([
    0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8, 0x65, 0xB0, 0x85, 0x05,
    0x00, 0x11, 0x12, 0x24, 0x60, 0x82, 0x90, 0x00,
  ])

  /// Documented, contact interface: Gemalto MultiApp v4.2.
  private static let gemaltoContact = Data([
    0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8, 0x65, 0xB0, 0x85, 0x04,
    0x02, 0x1B, 0x12, 0x00, 0xF6, 0x82, 0x90, 0x00,
  ])

  /// Documented, contact interface: Idemia ID.me, whose header carries
  /// an `80` byte of its own.
  private static let idemiaContact = Data([
    0x3B, 0xDD, 0x96, 0x00, 0x80, 0x31, 0xFE, 0x45, 0x00, 0x31, 0xB8, 0x64,
    0x04, 0x29, 0xEC, 0xC1, 0x73, 0x94, 0x01, 0x80, 0x82, 0x48,
  ])

  /// Field-observed Thales MultiApp v5.0 rev 2.0 contact ATR.
  private static let thalesRev2Contact = Data([
    0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8, 0x65, 0xB0, 0x85, 0x05,
    0x10, 0x24, 0x12, 0x24, 0x60, 0x82, 0x90, 0x00,
  ])

  /// Field-observed Thales MultiApp v5.0 rev 2.0 contactless synthesized ATR.
  private static let thalesRev2Contactless = Data([
    0x3B, 0x8F, 0x80, 0x01, 0x80, 0x31, 0xB8, 0x65, 0xB0, 0x85, 0x05, 0x10,
    0x24, 0x12, 0x24, 0x60, 0x82, 0x90, 0x00, 0x22,
  ])

  /// Undocumented MultiApp v5 revision for generation-only fallback testing.
  private static let undocumentedV5Contact = Data([
    0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8, 0x65, 0xB0, 0x85, 0x05,
    0x99, 0x99, 0x12, 0x24, 0x60, 0x82, 0x90, 0x00,
  ])

  /// Finnish biometric passport contactless PC/SC ATR (Thales MultiApp v5.0
  /// eMRTD chip with card service data `D8` = no `EF.DIR`).
  private static let finnishPassportContactless = Data([
    0x3B, 0x8C, 0x80, 0x01, 0x80, 0x31, 0xD8, 0x65, 0xB0, 0x85, 0x05, 0x00,
    0x11, 0x82, 0x90, 0x00, 0x32,
  ])

  @Test
  internal func documentedCardsAreNamedExactly() throws {
    let thales = try #require(
      CardTypeIdentification.identify(answerToReset: Self.thalesContact))
    #expect(thales.name == "Thales MultiApp v5.0 (FINEID S4-1 v4.0)")
    #expect(thales.confidence == .documented)

    let thalesRev2 = try #require(
      CardTypeIdentification.identify(answerToReset: Self.thalesRev2Contact))
    #expect(thalesRev2.name == "Thales MultiApp v5.0 (FINEID S4-1 v4.0)")
    #expect(thalesRev2.confidence == .documented)

    let gemalto = try #require(
      CardTypeIdentification.identify(answerToReset: Self.gemaltoContact))
    #expect(gemalto.name == "Gemalto MultiApp v4.2 (FINEID S4-1 v3.1)")
    #expect(gemalto.confidence == .documented)
  }

  @Test
  internal func aHeaderContainingTheCategoryByteIsStillParsed() throws {
    let identified = try #require(
      CardTypeIdentification.identify(answerToReset: Self.idemiaContact))
    #expect(identified.name == "Idemia ID.me IDeal Citiz 2.17-i (FINEID S1 v4.0)")
    #expect(identified.confidence == .documented)
  }

  @Test
  internal func anUndocumentedVariantIsNamedByGenerationOnly() throws {
    let identified = try #require(
      CardTypeIdentification.identify(answerToReset: Self.undocumentedV5Contact))
    #expect(identified.name == "Thales MultiApp v5")
    #expect(identified.confidence == .generationOnly)
  }

  @Test
  internal func bothInterfacesOfOneCardAgree() throws {
    let contact = try #require(
      CardTypeIdentification.identify(answerToReset: Self.thalesRev2Contact))
    let contactless = try #require(
      CardTypeIdentification.identify(answerToReset: Self.thalesRev2Contactless))
    #expect(contact == contactless)
  }

  @Test
  internal func preIssuingDataClassifiesModelsFieldByField() throws {
    let atr = try #require(AnswerToReset(bytes: Self.undocumentedV5Contact))
    let preIssuing = try #require(FineidPreIssuingData.from(answerToReset: atr))
    #expect(preIssuing.familyName == 0xB0)
    #expect(preIssuing.productName == 0x85)
    #expect(preIssuing.osVersion == 0x05)
    #expect(preIssuing.programVersion == 0x99)
    #expect(preIssuing.chipIdentifier == 0x99)
    #expect(FineidCardModel.classify(answerToReset: atr) == .thalesMultiAppV50)

    let gemaltoAtr = try #require(AnswerToReset(bytes: Self.gemaltoContact))
    #expect(FineidCardModel.classify(answerToReset: gemaltoAtr) == .gemaltoMultiAppV42)

    let passportAtr = try #require(AnswerToReset(bytes: Self.finnishPassportContactless))
    #expect(FineidCardModel.classify(answerToReset: passportAtr) == .finnishPassport)
    #expect(FineidCardModel.finnishPassport.contactlessAtrs == [passportAtr])
    let identifiedPassport = try #require(
      CardTypeIdentification.identify(answerToReset: Self.finnishPassportContactless)
    )
    #expect(identifiedPassport.name == "Finnish Passport (ICAO 9303)")
    #expect(identifiedPassport.confidence == .documented)
  }

  @Test
  internal func organizationalCardsRefuseCanTravelDocumentWithoutCardIo() {
    let cosmoXContact = Data([
      0x3B, 0xDD, 0x96, 0x00, 0x80, 0x31, 0xFE, 0x45, 0x00, 0x31, 0xB8, 0x64,
      0x04, 0x29, 0xEC, 0xC1, 0x73, 0x94, 0x01, 0x80, 0x83, 0x49,
    ])
    let cosmoXContactless = Data([
      0x3B, 0x8D, 0x80, 0x01, 0x00, 0x31, 0xB8, 0x64, 0x04, 0x29, 0xEC, 0xC1,
      0x73, 0x94, 0x01, 0x80, 0x83, 0x00,
    ])
    #expect(!DocumentKind(model: .idemiaCosmoX).capabilities.supportsCanTravelDocument)
    #expect(DocumentKind(model: .thalesMultiAppV50).capabilities.supportsCanTravelDocument)
    #expect(DocumentKind(model: .gemaltoMultiAppV42).capabilities.supportsCanTravelDocument)
    #expect(DocumentKind(model: .finnishPassport).capabilities.supportsCanTravelDocument)

    #expect(FineidCardModel.refusesCanTravelDocument(answerToReset: cosmoXContact))
    #expect(FineidCardModel.refusesCanTravelDocument(answerToReset: cosmoXContactless))
    #expect(FineidCardModel.refusesCanTravelDocument(answerToReset: Self.idemiaContact))
    #expect(!FineidCardModel.refusesCanTravelDocument(answerToReset: Self.thalesContact))
    #expect(!FineidCardModel.refusesCanTravelDocument(answerToReset: Self.gemaltoContact))
    #expect(
      !FineidCardModel.refusesCanTravelDocument(answerToReset: Self.finnishPassportContactless))
  }

  @Test
  internal func typedAtrAndAtsTablesValidateAndRejectMalformedAts() {
    #expect(FineidCardModel.thalesMultiAppV50.contactAtrs.count == 2)
    #expect(FineidCardModel.gemaltoMultiAppV42.contactAtrs.count == 1)
    #expect(FineidCardModel.idemiaCosmoX.contactAtrs.count == 1)
    #expect(FineidCardModel.thalesMultiAppV50.contactlessAtss.count == 1)
    #expect(FineidCardModel.gemaltoMultiAppV42.contactlessAtss.count == 1)
    #expect(FineidCardModel.idemiaCosmoX.contactlessAtss.isEmpty)

    #expect(AnswerToSelect(bytes: Data()) == nil)
    // DVV note's 17-byte Idemia contactless sequence has leading 0x3B (59 != 17).
    let malformedNoteBytes = Data([
      0x3B, 0x89, 0x80, 0x01, 0x00, 0x31, 0xB8, 0x64, 0x04, 0x29, 0xEC, 0xC1,
      0x73, 0x94, 0x01, 0x80, 0x83,
    ])
    #expect(AnswerToSelect(bytes: malformedNoteBytes) == nil)
  }

  @Test
  internal func nonsenseIsNotNamed() {
    #expect(CardTypeIdentification.identify(answerToReset: Data()) == nil)
    #expect(CardTypeIdentification.identify(answerToReset: Data([0x3B])) == nil)
    #expect(
      CardTypeIdentification.identify(
        answerToReset: Data([0x3B, 0x02, 0xAA, 0xBB])) == nil)
  }
}
