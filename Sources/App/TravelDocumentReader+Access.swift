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
    internal let attachment: ReaderAttachment
    private let answer: AnswerToReset?

    internal var isCurrent: Bool { attachment.isCurrent }

    fileprivate init(attachment: ReaderAttachment, answer: AnswerToReset?) {
      self.attachment = attachment
      self.answer = answer
    }

    internal func matches(_ source: ReadSource) -> Bool {
      guard case .readerSlot(let slot, let identifier) = source else { return false }
      return isCurrent && slot == attachment.slotName && identifier == attachment.document
    }

    internal func check(answerToReset bytes: Data?) throws(ReadError) {
      guard isCurrent else { throw .noCardPresent }
      guard let answer else {
        guard bytes?.isEmpty != false else { throw .noCardPresent }
        return
      }
      guard let bytes, !bytes.isEmpty else { throw .noCardPresent }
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
      guard observation.state == .validCard else { return .requireManualCan }
      guard let bytes = observation.answerToReset, !bytes.isEmpty else {
        guard let attachment = registry.attachment(for: insertion),
          attachment.accessNumber != nil
        else { return .requireManualCan }
        return .allowStoredCan(StoredAccess(attachment: attachment, answer: nil))
      }
      switch FineidCardModel.travelAccess(answerToReset: bytes) {
      case .blocked:
        return .blockedNotTravelDocument
      case .invalidFrame:
        return .readerFailure
      case .manual:
        // An unfamiliar ATR never starts an automatic first read.
        guard let attachment = registry.attachment(for: insertion),
          attachment.accessNumber != nil, let answer = AnswerToReset(bytes: bytes)
        else { return .requireManualCan }
        return .allowStoredCan(StoredAccess(attachment: attachment, answer: answer))
      case .recognized(_, let answer):
        guard let attachment = registry.attachment(for: insertion) else { return .requireManualCan }
        #if os(iOS)
          if observation.cardModel == .finnishPassport, attachment.accessNumber == nil {
            return .requireManualCan
          }
        #endif
        return .allowStoredCan(StoredAccess(attachment: attachment, answer: answer))
      }
    }
  }

  /// A delayed read cannot seed the replacement's cache, even on a slot reset.
  @MainActor
  internal static func complete(
    _ request: Request,
    capture: Capture,
    source: ReadSource,
    attachment: ReaderAttachment,
    registry: DocumentRegistry
  ) throws(ReadError) -> ReadResult {
    guard registry.travelAttachment(for: source) === attachment else { throw .noCardPresent }
    let result = try request.accept(capture, source: source, binding: attachment.document)
    guard registry.travelAttachment(for: source) === attachment else { throw .noCardPresent }
    attachment.remember(request.access)
    return result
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

extension DocumentRegistry {
  /// Validate both the reader handle and insertion before borrowing local access.
  internal func travelAttachment(for source: TravelDocumentReader.ReadSource) -> ReaderAttachment? {
    guard case .readerSlot(let name, let document) = source,
      let insertion = insertions[name], insertion.documentID == document,
      TravelTab.accepts(insertion.observation)
    else { return nil }
    return attachment(for: insertion)
  }

  internal func travelAttachment(on route: CardSessionRoute) -> ReaderAttachment? {
    guard case .reader(let choice) = route, route.isCurrent(in: self),
      let insertion = insertions.values.first(where: { $0.documentID == choice.document })
    else { return nil }
    return travelAttachment(for: .readerSlot(insertion.slotName, choice.document))
  }
}
