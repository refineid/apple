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
    private let attachment: ReaderAttachment
    private let answer: AnswerToReset

    internal var isCurrent: Bool { attachment.isCurrent }

    fileprivate init(attachment: ReaderAttachment, answer: AnswerToReset) {
      self.attachment = attachment
      self.answer = answer
    }

    internal func matches(_ source: ReadSource) -> Bool {
      guard case .readerSlot(let slot, let identifier) = source else { return false }
      return isCurrent && slot == attachment.slotName && identifier == attachment.document
    }

    internal func check(answerToReset bytes: Data?) throws(ReadError) {
      guard isCurrent, let bytes, !bytes.isEmpty else { throw .noCardPresent }
      guard let live = AnswerToReset(bytes: bytes) else { throw .communicationInterrupted }
      guard live == answer else { throw .noCardPresent }
    }
  }

  /// Eligibility is evaluated for the selected observation only.
  internal enum AutoReadPolicy: Equatable, Sendable {
    case allowStoredCan(StoredAccess)
    case blockedNotTravelDocument
    case readerFailure
    case requireManualCan

    internal var failureMessage: String? {
      switch self {
      case .blockedNotTravelDocument:
        ReadError.notTravelDocument.errorDescription
      case .readerFailure:
        ReadError.communicationInterrupted.errorDescription
      case .allowStoredCan, .requireManualCan:
        nil
      }
    }

    @MainActor
    fileprivate static func evaluate(_ insertion: LocalInsertion, in registry: DocumentRegistry)
      -> Self
    {
      let observation = insertion.observation
      guard observation.state == .validCard, let bytes = observation.answerToReset
      else { return .requireManualCan }
      switch FineidCardModel.travelAccess(answerToReset: bytes) {
      case .blocked:
        return .blockedNotTravelDocument
      case .invalidFrame:
        return .readerFailure
      case .manual:
        return .requireManualCan
      #if os(iOS)
        // Passport CAN entry stays manual, even in a previously used slot.
        case .recognized(.finnishPassport, _):
          return .requireManualCan
      #endif
      case .recognized(_, let answer):
        guard let attachment = registry.attachment(for: insertion) else { return .requireManualCan }
        return .allowStoredCan(StoredAccess(attachment: attachment, answer: answer))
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
    return AutoReadPolicy.evaluate(insertion, in: registry)
  }
}
