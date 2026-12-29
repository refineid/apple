// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// DVV Technology note - ATR/ATS bytes v1.0, with observations from
/// Documentation/card-types.md and synthetic variants labeled below.
@Suite
internal struct CardTypeIdentificationTests {
  /// Documented, contact interface: Thales MultiApp v5.0 rev 1.0.
  private static let thalesContact = WireHex.data("3B7F9600008031B865B085050011122460829000")

  /// Documented, contact interface: Gemalto MultiApp v4.2.
  private static let gemaltoContact = WireHex.data("3B7F9600008031B865B08504021B1200F6829000")

  /// Documented, contact interface: Idemia ID.me, whose header carries
  /// an `80` byte of its own.
  private static let idemiaContact = WireHex.data("3BDD96008031FE450031B8640429ECC1739401808248")

  /// Field-observed Thales MultiApp v5.0 rev 2.0 contact ATR.
  private static let thalesRev2Contact = WireHex.data("3B7F9600008031B865B085051024122460829000")

  /// Field-observed Thales MultiApp v5.0 rev 2.0 contactless synthesized ATR.
  private static let thalesRev2Contactless = WireHex.data(
    "3B8F80018031B865B08505102412246082900022")

  /// Undocumented MultiApp v5 revision for generation-only fallback testing.
  private static let undocumentedV5Contact = WireHex.data(
    "3B7F9600008031B865B085059999122460829000")

  /// Finnish biometric passport contactless PC/SC ATR (Thales MultiApp v5.0
  /// eMRTD chip with card service data `D8` = no `EF.DIR`).
  private static let finnishPassportContactless = WireHex.data("3B8C80018031D865B08505001182900032")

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
    let cosmoXContact = WireHex.data("3BDD96008031FE450031B8640429ECC1739401808349")
    let cosmoXContactless = WireHex.data("3B8D80010031B8640429ECC1739401808304")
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
    let malformedNoteBytes = WireHex.data("3B8980010031B8640429ECC17394018083")
    #expect(AnswerToSelect(bytes: malformedNoteBytes) == nil)
  }

  @Test
  internal func nonsenseIsNotNamed() {
    #expect(CardTypeIdentification.identify(answerToReset: Data()) == nil)
    #expect(CardTypeIdentification.identify(answerToReset: WireHex.data("3B")) == nil)
    #expect(
      CardTypeIdentification.identify(
        answerToReset: WireHex.data("3B02AABB")) == nil)
  }
}
