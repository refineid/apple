// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// In-scope FINEID card models classified from typed ATR/ATS data, mirroring
/// `refineid_atr::FineidCardModel`.
public enum FineidCardModel: Equatable, Hashable, Sendable, CaseIterable {
  /// Gemalto MultiApp v4.2 -- Citizen eID, FINEID S4-1 v3.1.
  case gemaltoMultiAppV42

  /// Idemia Cosmo X -- Social welfare and organizational, FINEID S1 v5.0.
  case idemiaCosmoX

  /// Thales MultiApp v5.0 -- Citizen eID, FINEID S4-1 v4.0.
  case thalesMultiAppV50

  /// Human-readable DVV card name.
  public var displayName: String {
    switch self {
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
    case .gemaltoMultiAppV42:
      raw = FineidCardTypeValues.gemaltoMultiAppV42ContactAtrs

    case .idemiaCosmoX:
      raw = FineidCardTypeValues.idemiaCosmoXContactAtrs

    case .thalesMultiAppV50:
      raw = FineidCardTypeValues.thalesMultiAppV5ContactAtrs
    }
    return raw.compactMap { AnswerToReset(bytes: Data($0)) }
  }

  /// Known valid contactless-interface ISO/IEC 14443-4 ATSs for this model.
  public var contactlessAtss: [AnswerToSelect] {
    let raw: [[UInt8]]
    switch self {
    case .gemaltoMultiAppV42:
      raw = FineidCardTypeValues.gemaltoMultiAppV42ContactlessAtss

    case .idemiaCosmoX:
      raw = []

    case .thalesMultiAppV50:
      raw = FineidCardTypeValues.thalesMultiAppV5ContactlessAtss
    }
    return raw.compactMap { AnswerToSelect(bytes: Data($0)) }
  }

  /// Field-driven classification from ``FineidPreIssuingData`` (FINEID S4-1
  /// section 3.3.1), with exact historical-bytes fallback for models without
  /// FINEID pre-issuing data (``idemiaCosmoX``).
  public static func classify(answerToReset: AnswerToReset) -> Self? {
    if let preIssuing = FineidPreIssuingData.from(answerToReset: answerToReset),
      let fromPreIssuing = Self.from(preIssuing: preIssuing)
    {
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
}
