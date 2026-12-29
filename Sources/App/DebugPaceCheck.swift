// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG

  import CardCore
  import CryptoTokenKit
  import Foundation

  /// Times one PACE handshake over an attached reader.
  ///
  /// This exists because the phone cannot answer the question it raises. A
  /// system NFC session is bounded, so a handshake that runs long is cut
  /// off part way and every measurement afterwards describes the wreckage
  /// rather than the handshake. A reader has no such bound: the card stays
  /// powered, PACE finishes however long it takes, and the timings are of
  /// the protocol rather than of a deadline.
  ///
  /// Finishing matters for its own sake too. MultiApp v5 deliberately
  /// delays CAN-PACE after unsuccessful attempts, and an interrupted run
  /// may be counted as another presentation. The public security target
  /// does not disclose the counter's reset rule; see
  /// `Documentation/bugs/2026-08-09-thales-can-pace-delay.md`.
  internal enum DebugPaceCheck {
    /// Avoid taking the first card from an unordered inventory.
    internal static func perform() -> DebugModeReport {
      guard let manager = TKSmartCardSlotManager.default else {
        return DebugModeReport(lines: ["No slot manager"], succeeded: false)
      }
      guard
        let observation = DebugPaceCard.attached(
          names: manager.slotNames,
          marked: { PrimeStore.isRegistrationFieldMarked },
          capture: { name -> TKSmartCard? in
            guard let slot = manager.slotNamed(name), slot.state == .validCard else { return nil }
            return slot.makeSmartCard()
          },
          liveAnswer: Self.liveAnswer)
      else {
        return DebugModeReport(
          lines: ["PACE requires one available contactless citizen card"], succeeded: false)
      }
      return Self.run(on: observation.handle, candidate: observation.card)
    }

    private static func liveAnswer(_ card: TKSmartCard) -> Data? {
      guard card.isValid, card.slot.state == .validCard else { return nil }
      return card.slot.atr?.bytes
    }

    private static func run(on card: TKSmartCard, candidate: DebugPaceCard) -> DebugModeReport {
      do {
        return try SmartCardChannel(card).withSession { channel in
          guard
            candidate.canReadAttachedCard(
              marked: PrimeStore.isRegistrationFieldMarked, liveAnswer: Self.liveAnswer(card))
          else { return DebugModeReport(lines: ["Reader unavailable"], succeeded: false) }
          let file = try CardOperations(channel: channel).readCardAccessFile()
          guard let suite = try CardAccess(file: file).genericMappingSuite else {
            return DebugModeReport(lines: ["No supported PACE suite"], succeeded: false)
          }
          guard
            let accessNumber = candidate.selectedNumber(
              in: .attachedReader,
              currentAnswer: { Self.liveAnswer(card) },
              selected: PrimeStore.selectedContactless(lookupID:))
          else {
            return DebugModeReport(
              lines: ["PACE skipped. No eligible personal registration."], succeeded: false)
          }
          return DebugPaceCard.measure(channel: channel, suite: suite, number: accessNumber)
        }
      } catch {
        return DebugModeReport(lines: ["PACE check failed"], succeeded: false)
      }
    }
  }
#endif
