// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct CardTypeIdentificationTests {
  /// Synthetic program and chip combination outside the published v5 profiles.
  private static let undocumentedV5 = WireHex.data("3B7F9600008031B865B085059998122460829000")

  @Test(arguments: [
    (CardAnswers.thalesV50, "Thales MultiApp v5.0 (FINEID S4-1 v4.0)"),
    (CardAnswers.thalesV51, "Thales MultiApp v5.1 (FINEID S4-1 v4.2)"),
    (CardAnswers.gemaltoV42, "Gemalto MultiApp v4.2 (FINEID S4-1 v3.1)"),
    (CardAnswers.gemaltoV30, "Gemalto MultiApp v3.0 (FINEID S4-1 v3.0)"),
    (CardAnswers.passport, "Finnish Passport (ICAO 9303)"),
    (CardAnswers.cosmoX, "Idemia Cosmo X (FINEID S1 v5.0)"),
    (CardAnswers.idMe, "Idemia ID.me IDeal Citiz 2.17-i (FINEID S1 v4.0)"),
    (CardAnswers.oberthur, "Oberthur Cosmo v7 IAS-ECC"),
    (CardAnswers.setec, "Setec SetCOS 5.1.X"),
    (CardAnswers.segenmark, "Segenmark FINEID"),
  ])
  internal func documentedCardsAreNamedExactly(answer: Data, expectedName: String) throws {
    let identity = try #require(CardTypeIdentification.identify(answerToReset: answer))
    #expect(identity.name == expectedName)
    #expect(identity.confidence == .documented)
  }

  @Test
  internal func anUndocumentedVariantIsNamedByGenerationOnly() throws {
    let identified = try #require(
      CardTypeIdentification.identify(answerToReset: Self.undocumentedV5))
    #expect(identified.name == "Thales MultiApp v5")
    #expect(identified.confidence == .generationOnly)
    let variantPassport = WireHex.data("3B0C8031D865B085059998829000")
    let passport = try #require(CardTypeIdentification.identify(answerToReset: variantPassport))
    #expect(passport == identified)
    let answer = try #require(AnswerToReset(bytes: variantPassport))
    #expect(FineidCardModel.classify(answerToReset: answer) == .finnishPassport)
  }

  @Test
  internal func bothInterfacesOfOneCardAgree() throws {
    for (contact, contactless) in [
      (CardAnswers.thalesV51, CardAnswers.thalesV51Contactless),
      (CardAnswers.cosmoX, CardAnswers.cosmoXContactless),
      (CardAnswers.idMe, CardAnswers.idMeContactless),
    ] {
      let identity = try #require(CardTypeIdentification.identify(answerToReset: contact))
      #expect(CardTypeIdentification.identify(answerToReset: contactless) == identity)
      #expect(
        FineidCardModel.travelAccess(answerToReset: contactless)
          == FineidCardModel.travelAccess(answerToReset: contact))
    }
  }

  @Test
  internal func preIssuingDataClassifiesModelsFieldByField() throws {
    let atr = try #require(AnswerToReset(bytes: Self.undocumentedV5))
    let parsed = try #require(FineidPreIssuingData.from(answerToReset: atr))
    // FINEID S4-1 section 3.3.1 with distinct synthetic program and chip IDs.
    let family: UInt8 = 0xB0
    let product: UInt8 = 0x85
    let version: UInt8 = 0x05
    let program: UInt8 = 0x99
    let chip: UInt8 = 0x98
    #expect(parsed.familyName == family)
    #expect(parsed.productName == product)
    #expect(parsed.osVersion == version)
    #expect(parsed.programVersion == program)
    #expect(parsed.chipIdentifier == chip)
    #expect(FineidCardModel.classify(answerToReset: atr) == .thalesMultiAppV5)
  }

  @Test
  internal func travelAccessDependsOnTheCardProfile() throws {
    for blocked in [
      CardAnswers.cosmoX, CardAnswers.cosmoXContactless, CardAnswers.idMe,
      CardAnswers.idMeContactless,
      CardAnswers.oberthur, CardAnswers.setec, CardAnswers.segenmark,
    ] {
      #expect(FineidCardModel.travelAccess(answerToReset: blocked) == .blocked)
    }
    #expect(FineidCardModel.travelAccess(answerToReset: CardAnswers.gemaltoV30) == .manual)
    for (answer, model) in [
      (CardAnswers.thalesV50, FineidCardModel.thalesMultiAppV5),
      (CardAnswers.thalesV51, .thalesMultiAppV5),
      (CardAnswers.gemaltoV42, .gemaltoMultiAppV4),
      (CardAnswers.passport, .finnishPassport),
    ] {
      let expected = try #require(AnswerToReset(bytes: answer))
      #expect(FineidCardModel.travelAccess(answerToReset: answer) == .recognized(model, expected))
    }
  }

  @Test
  internal func ambiguousOrIncompleteObjectsCannotAuthorizeStoredAccess() throws {
    let contradictoryV4 = WireHex.data("3B7F9600008031D865B08504021B1200F6829000")
    let unsupportedServices = WireHex.data("3B0980310065B085050011")
    let twoServiceOctets = WireHex.data("3B0A8032B8D865B085050011")
    let repeatedIdentity = WireHex.data("3B0F8031B865B08505001165B085050011")
    let repeatedServices = WireHex.data("3B0B8031B865B08505001131D8")
    let missingServices = WireHex.data("3B078065B085050011")
    let truncatedObject = WireHex.data("3B0A8031B865B08505001182")
    let partialVersion = WireHex.data("3B078031B865B08505")
    for frame in [
      repeatedIdentity, repeatedServices, missingServices, truncatedObject, partialVersion,
      contradictoryV4, unsupportedServices, twoServiceOctets,
    ] {
      let answer = try #require(AnswerToReset(bytes: frame))
      #expect(FineidCardModel.classify(answerToReset: answer) == nil)
      #expect(CardTypeIdentification.identify(answerToReset: frame) == nil)
      #expect(FineidCardModel.travelAccess(answerToReset: frame) == .manual)
    }
  }

  @Test
  internal func referenceHistoriesAndAtsFramesMatchIndependentFixtures() throws {
    let thales = FineidCardModel.thalesMultiAppV5
    let gemalto = FineidCardModel.gemaltoMultiAppV4
    let cosmo = FineidCardModel.idemiaCosmoX
    let passport = FineidCardModel.finnishPassport
    let first = try #require(AnswerToReset(bytes: CardAnswers.thalesV50))
    let second = try #require(AnswerToReset(bytes: CardAnswers.thalesV51))
    let citizen = try #require(AnswerToReset(bytes: CardAnswers.gemaltoV42))
    let organization = try #require(AnswerToReset(bytes: CardAnswers.cosmoX))
    let travel = try #require(AnswerToReset(bytes: CardAnswers.passport))
    #expect(thales.contactAtrs == [first, second])
    #expect(gemalto.contactAtrs == [citizen])
    #expect(cosmo.contactAtrs == [organization])
    #expect(passport.contactlessAtrs == [travel])
    #expect(
      thales.contactlessAtss.map(\.bytes) == [CardAnswers.thalesV50Ats, CardAnswers.thalesV51Ats])
    #expect(gemalto.contactlessAtss.map(\.bytes) == [CardAnswers.gemaltoV42Ats])
    #expect(cosmo.contactlessAtss.isEmpty)
    #expect(AnswerToSelect(bytes: Data()) == nil)
    #expect(AnswerToSelect(bytes: CardAnswers.malformedCosmoX) == nil)
    #expect(AnswerToReset(bytes: CardAnswers.malformedCosmoX) == nil)
    #expect(AnswerToReset(bytes: CardAnswers.oberthurAsPrinted) == nil)
    #expect(CardAnswers.oberthurAsPrinted.dropLast() == CardAnswers.oberthur.dropLast())
  }

  @Test
  internal func nonsenseIsNotNamed() {
    let directConvention = WireHex.data("3B")
    let unknown = WireHex.data("3B02AABB")
    for answer in [Data(), directConvention, unknown] {
      #expect(CardTypeIdentification.identify(answerToReset: answer) == nil)
    }
  }
}
