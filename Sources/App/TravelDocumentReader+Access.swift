// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension TravelDocumentReader {
  /// One selected insertion whose history permits an automatic read.
  ///
  /// The insertion ID distinguishes replacements with identical historical
  /// bytes. The history check catches stale observations after a reset.
  internal struct StoredAccess: Equatable, Sendable {
    private let slotName: String
    private let document: DocumentID
    private let answer: AnswerToReset

    fileprivate init(insertion: LocalInsertion, answer: AnswerToReset) {
      slotName = insertion.slotName
      document = insertion.documentID
      self.answer = answer
    }

    internal func matches(_ source: ReadSource) -> Bool {
      guard case .readerSlot(let slot, let identifier) = source else { return false }
      return slot == slotName && identifier == document
    }

    internal func matches(answerToReset: Data?) -> Bool {
      guard let answerToReset else { return false }
      return AnswerToReset(bytes: answerToReset) == answer
    }
  }

  /// Eligibility is evaluated for the selected observation only.
  internal enum AutoReadPolicy: Equatable, Sendable {
    case allowStoredCan(StoredAccess)
    case blockedNotTravelDocument
    case requireManualCan

    internal static func evaluate(_ insertion: LocalInsertion) -> Self {
      let observation = insertion.observation
      guard observation.state == .validCard, let bytes = observation.answerToReset
      else { return .requireManualCan }
      switch FineidCardModel.travelAccess(answerToReset: bytes) {
      case .blocked:
        return .blockedNotTravelDocument
      case .manual:
        return .requireManualCan
      #if os(iOS)
        // Passport CAN entry stays manual, even in a previously used slot.
        case .recognized(.finnishPassport, _):
          return .requireManualCan
      #endif
      case .recognized(_, let answer):
        return .allowStoredCan(StoredAccess(insertion: insertion, answer: answer))
      }
    }
  }

  @MainActor
  internal static func attachedCardAutoReadPolicy(
    slotName: String?, registry: DocumentRegistry
  ) -> AutoReadPolicy {
    guard let slotName, let insertion = registry.insertions[slotName] else {
      return .requireManualCan
    }
    return AutoReadPolicy.evaluate(insertion)
  }
}
