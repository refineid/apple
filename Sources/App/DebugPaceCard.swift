// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import CardCore
  import Foundation

  /// Eligibility for a local, explicitly requested CAN timing probe.
  ///
  /// The reader's ATR names a family, never a unique chip. An eligible
  /// probe can make one attempt with the current personal registration.
  /// Only the card can confirm that the number belongs to this insertion.
  internal struct DebugPaceCard {
    internal enum Field {
      case attachedReader
      case phone
    }

    private let answer: Data
    private let lookup: PrimeLookupIdentifier

    internal init?(answerToReset: Data) {
      guard AnswerToReset.indicatesContactlessInterface(bytes: answerToReset),
        case .recognized(let model, _) = FineidCardModel.travelAccess(answerToReset: answerToReset),
        let key = PrimeLookupIdentifier(answerToReset: answerToReset)
      else { return nil }
      let capabilities = DocumentKind(model: model).capabilities
      guard capabilities.canAuthenticate, capabilities.unsealCredential == .personalCan else {
        return nil
      }
      answer = answerToReset
      lookup = key
    }

    /// Discover a single eligible handle and retain that exact object.
    ///
    /// Reopening a slot after enumeration can silently select a replacement
    /// with the same ATR. Only the original handle knows about its removal.
    internal static func attached<Handle>(
      names: [String],
      marked: () -> Bool,
      capture: (String) -> Handle?,
      liveAnswer: (Handle) -> Data?
    ) -> (handle: Handle, card: Self)? {
      guard !marked() else { return nil }
      var observed: (handle: Handle, card: Self)?
      for name in Set(names) where CardTransport.transport(forSlotNamed: name) == .reader {
        guard let handle = capture(name), let bytes = liveAnswer(handle),
          let candidate = Self(answerToReset: bytes)
        else { continue }
        guard observed == nil else { return nil }
        observed = (handle, candidate)
      }
      guard let observed, !marked(), liveAnswer(observed.handle) == observed.card.answer else {
        return nil
      }
      return observed
    }

    internal static func measure(
      channel: some CardChannel, suite: PaceInfo, number: CardAccessNumber
    ) -> DebugModeReport {
      measure(suite: suite) {
        _ = try PaceEstablishment(channel: channel).establish(
          with: PacePassword(cardAccessNumber: number), suite: suite)
      }
    }

    /// Report a failure's duration without interpolating the underlying error.
    internal static func measure(suite: PaceInfo, attempt: () throws -> Void) -> DebugModeReport {
      let started = ContinuousClock.now
      let succeeded: Bool
      do {
        try attempt()
        succeeded = true
      } catch {
        succeeded = false
      }
      let elapsed = TraceTiming.milliseconds(started.duration(to: ContinuousClock.now))
      let outcome = succeeded ? "completed in" : "failed after"
      return DebugModeReport(
        lines: ["PACE \(suite.summary) \(outcome) \(elapsed) ms"], succeeded: succeeded)
    }

    /// Check again once the reader session is ours, before card I/O.
    internal func canReadAttachedCard(marked: Bool, liveAnswer: Data?) -> Bool {
      !marked && liveAnswer == answer
    }

    /// The phone owns a marked NFC hold.
    ///
    /// Leave the app's hold alone on an attached reader. Check the
    /// original session on both sides of the protected-storage lookup.
    internal func selectedNumber(
      in field: Field,
      currentAnswer: () -> Data?,
      selected: (PrimeLookupIdentifier) -> PrimeStore.ContactlessMatch?
    ) -> CardAccessNumber? {
      guard currentAnswer() == answer,
        let match = selected(lookup), match.isRegistrationField == (field == .phone),
        match.identity.cardNumbering == .citizen,
        currentAnswer() == answer
      else { return nil }
      return CardAccessNumber(digits: match.identity.can)
    }
  }
#endif
