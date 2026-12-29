// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Card capability profiles.
///
/// OS generations select operations while exact
/// reference histories select the more specific names shown to the user.
public enum FineidCardModel: Equatable, Hashable, Sendable, CaseIterable {
  case finnishPassport
  case gemaltoMultiAppV4
  case idemiaCosmoX
  case thalesMultiAppV5

  private typealias Values = FineidCardTypeValues

  /// Eligibility is always scoped to one reader observation.
  public enum TravelAccess: Equatable, Sendable {
    case blocked
    case manual
    case recognized(FineidCardModel)
  }

  /// The most specific name the capability profile alone establishes.
  public var displayName: String {
    switch self {
    case .finnishPassport:
      Values.passport.name
    case .gemaltoMultiAppV4:
      Values.Generation.gemaltoV4.name
    case .idemiaCosmoX:
      Values.cosmoX.name
    case .thalesMultiAppV5:
      Values.Generation.thalesV5.name
    }
  }

  /// Known historical bytes on the contact interface.
  public var contactAtrs: [AnswerToReset] {
    switch self {
    case .finnishPassport:
      []
    case .idemiaCosmoX:
      [AnswerToReset(reference: Values.cosmoX)]
    case .gemaltoMultiAppV4, .thalesMultiAppV5:
      multiAppReferences.map(AnswerToReset.init(reference:))
    }
  }

  /// Known historical bytes observed through contactless PC/SC.
  public var contactlessAtrs: [AnswerToReset] {
    self == .finnishPassport ? [AnswerToReset(reference: Values.passport)] : []
  }

  /// Contactless ISO/IEC 14443-4 answers from the same reference histories.
  public var contactlessAtss: [AnswerToSelect] {
    multiAppReferences.map(Values.multiAppAts)
  }

  private var multiAppReferences: [Values.Reference] {
    switch self {
    case .gemaltoMultiAppV4:
      [Values.gemaltoV42]
    case .thalesMultiAppV5:
      [Values.thalesV50, Values.thalesV51]
    case .finnishPassport, .idemiaCosmoX:
      []
    }
  }

  /// Classify the FINEID pre-issuing object and card services together.
  public static func classify(answerToReset answer: AnswerToReset) -> Self? {
    if answer.historicalBytes == Values.cosmoX.historicalBytes { return .idemiaCosmoX }
    guard let history = FineidCardHistory(answer),
      let generation = history.identity?.generation,
      let services = history.services
    else { return nil }
    switch generation {
    case .thalesV5:
      return services & Values.cardServiceDataEfDirBit == 0 ? .finnishPassport : .thalesMultiAppV5
    case .gemaltoV4:
      return .gemaltoMultiAppV4
    case .gemaltoV3:
      return nil
    }
  }

  /// Missing or unknown cards never authorize a stored credential.
  ///
  /// A malformed reported frame or a known non-travel card also rules out a manual attempt.
  public static func travelAccess(answerToReset bytes: Data) -> TravelAccess {
    if bytes.isEmpty { return .manual }
    guard let answer = AnswerToReset(bytes: bytes) else { return .blocked }
    if let model = classify(answerToReset: answer) {
      return DocumentKind(model: model).capabilities.supportsCanTravelDocument
        ? .recognized(model) : .blocked
    }
    let refused = Values.withoutTravelDocument.contains { reference in
      reference.historicalBytes == answer.historicalBytes
    }
    return refused ? .blocked : .manual
  }
}
