// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// In-scope FINEID card models classified from typed ATR/ATS data, mirroring
/// `refineid_atr::FineidCardModel`.
public enum FineidCardModel: Equatable, Hashable, Sendable, CaseIterable {
  /// Finnish biometric passport (ICAO Doc 9303 eMRTD, Thales MultiApp v5.0
  /// chip without `EF.DIR`).
  case finnishPassport

  /// Gemalto MultiApp v4.2 -- Citizen eID, FINEID S4-1 v3.1.
  case gemaltoMultiAppV42

  /// Idemia Cosmo X -- Social welfare and organizational, FINEID S1 v5.0.
  case idemiaCosmoX

  /// Thales MultiApp v5.0 -- Citizen eID, FINEID S4-1 v4.0.
  case thalesMultiAppV50

  /// Human-readable DVV card name.
  public var displayName: String {
    switch self {
    case .finnishPassport:
      "Finnish Passport (ICAO 9303)"

    case .gemaltoMultiAppV42:
      "Gemalto MultiApp v4.2 (FINEID S4-1 v3.1)"

    case .idemiaCosmoX:
      "Idemia Cosmo X (FINEID S1 v5.0)"

    case .thalesMultiAppV50:
      "Thales MultiApp v5.0 (FINEID S4-1 v4.0)"
    }
  }

  /// Known valid contact-interface ATRs for this model.
  public var contactAtrs: [AnswerToReset] {
    let raw: [[UInt8]]
    switch self {
    case .finnishPassport:
      raw = []

    case .gemaltoMultiAppV42:
      raw = FineidCardTypeValues.gemaltoMultiAppV42ContactAtrs

    case .idemiaCosmoX:
      raw = FineidCardTypeValues.idemiaCosmoXContactAtrs

    case .thalesMultiAppV50:
      raw = FineidCardTypeValues.thalesMultiAppV5ContactAtrs
    }
    return raw.compactMap { AnswerToReset(bytes: Data($0)) }
  }

  /// Known valid contactless-interface PC/SC ATRs for this model.
  public var contactlessAtrs: [AnswerToReset] {
    let raw: [[UInt8]]
    switch self {
    case .finnishPassport:
      raw = FineidCardTypeValues.finnishPassportContactlessAtrs

    case .gemaltoMultiAppV42, .idemiaCosmoX, .thalesMultiAppV50:
      raw = []
    }
    return raw.compactMap { AnswerToReset(bytes: Data($0)) }
  }

  /// Known valid contactless-interface ISO/IEC 14443-4 ATSs for this model.
  public var contactlessAtss: [AnswerToSelect] {
    let raw: [[UInt8]]
    switch self {
    case .finnishPassport, .idemiaCosmoX:
      raw = []

    case .gemaltoMultiAppV42:
      raw = FineidCardTypeValues.gemaltoMultiAppV42ContactlessAtss

    case .thalesMultiAppV50:
      raw = FineidCardTypeValues.thalesMultiAppV5ContactlessAtss
    }
    return raw.compactMap { AnswerToSelect(bytes: Data($0)) }
  }

  /// Whether this card model carries an ICAO Doc 9303 travel document (`eMRTD`)
  /// application reachable with a printed Card Access Number (CAN).
  ///
  /// Organizational cards (``idemiaCosmoX``) carry no eMRTD application and
  /// authenticate PACE with PIN/PUK instead of a CAN, so no CAN may ever be
  /// sent to them.
  public var supportsCanTravelDocument: Bool {
    switch self {
    case .finnishPassport, .gemaltoMultiAppV42, .thalesMultiAppV50:
      true

    case .idemiaCosmoX:
      false
    }
  }

  /// Field-driven classification from ``FineidPreIssuingData`` (FINEID S4-1
  /// section 3.3.1), distinguishing eMRTD-only Finnish passports by the
  /// ISO/IEC 7816-4 card service data `EF.DIR` bit, with exact historical-bytes
  /// fallback for models without FINEID pre-issuing data (``idemiaCosmoX``).
  public static func classify(answerToReset: AnswerToReset) -> Self? {
    if let preIssuing = FineidPreIssuingData.from(answerToReset: answerToReset),
      let fromPreIssuing = Self.from(preIssuing: preIssuing)
    {
      if fromPreIssuing == .thalesMultiAppV50,
        let serviceData = FineidPreIssuingData.cardServiceData(from: answerToReset),
        serviceData & FineidCardTypeValues.cardServiceDataEfDirBit == 0
      {
        return .finnishPassport
      }
      return fromPreIssuing
    }
    if Self.idemiaCosmoX.contactAtrs.contains(answerToReset) {
      return .idemiaCosmoX
    }
    return nil
  }

  /// Identifies a MultiApp model from its typed ``FineidPreIssuingData`` fields.
  public static func from(preIssuing: FineidPreIssuingData) -> Self? {
    guard
      preIssuing.familyName == FineidCardTypeValues.preIssuingFamilyMarker,
      preIssuing.productName == FineidCardTypeValues.preIssuingProductMarker
    else {
      return nil
    }
    switch preIssuing.osVersion {
    case FineidCardTypeValues.fifthGeneration:
      return .thalesMultiAppV50

    case FineidCardTypeValues.gemaltoV42OsVersion:
      return .gemaltoMultiAppV42

    default:
      return nil
    }
  }

  /// Whether `answerToReset` identifies a card (such as an Idemia Cosmo X
  /// organizational card or a legacy non-eMRTD card) that must never receive a
  /// CAN-PACE attempt.
  public static func refusesCanTravelDocument(answerToReset: Data) -> Bool {
    if let parsed = AnswerToReset(bytes: answerToReset),
      let model = Self.classify(answerToReset: parsed)
    {
      return !model.supportsCanTravelDocument
    }
    if let identified = CardTypeIdentification.identify(answerToReset: answerToReset) {
      let allowedPrefixes = ["Finnish Passport", "Gemalto", "Thales"]
      return !allowedPrefixes.contains { identified.name.hasPrefix($0) }
    }
    return false
  }
}
