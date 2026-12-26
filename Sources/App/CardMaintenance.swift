// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Dispatch
import Foundation

/// Card activation and PIN operations over an attached reader or NFC.
///
/// A mutation, its retry-floor probe, and its resulting state read share
/// one exclusive session. An NFC action therefore presents one system
/// sheet and never opens another sheet merely to refresh counters.
internal enum CardMaintenance {
  #if REFINEID_LOCAL_CARD && os(iOS)
    /// Result of one PACE-authenticated card hold or reader session.
    ///
    /// A rejected CAN remains distinct because RAPP must terminate that
    /// peer session immediately; neither a missing card nor an unrelated
    /// card failure proves rejection.
    internal enum CardSessionResult<Payload: Sendable>: Sendable {
      case connected(Payload)
      case failed
      case wrongCardAccessNumber
    }
  #endif

  internal enum ConnectionSnapshotResult: Sendable {
    case connected(Snapshot)
    case failed
    case wrongCardAccessNumber
  }

  internal enum ConnectionFailure: Error {
    case failed
    case wrongCardAccessNumber
  }

  internal enum Outcome: Equatable, Sendable {
    case alreadyActivated
    case failed
    case floorRefused(RetryFloorVerdict)
    case invalidated
    case invalidEntry
    case noCard
    case pin2ChangeRequired
    case pinBlocked
    case rejected(remaining: RetryCount)
    case success
  }

  internal final class UncheckedCard: @unchecked Sendable {
    internal let card: TKSmartCard

    internal init(_ card: TKSmartCard) {
      self.card = card
    }
  }

  /// Runs `work` on the card over `transport`.
  ///
  /// Over the phone's own antenna the sheet draws the meter of
  /// `operation`: the card found, the secure channel, then the
  /// operation's own steps, finished or broken at the step `failedStep`
  /// names for the answer (nil when the answer is a success).
  ///
  /// `opener` names what opens a sealed card: the card access number, and
  /// for an organization card the PIN the operation spends.
  internal static func onCard<Answer: Sendable>(
    transport: Transport,
    opener: CardOpener<Answer>,
    operation: NearFieldOperation,
    failedStep: @escaping @Sendable (Answer) -> NearFieldStep?,
    _ work: @escaping @Sendable (CardOperations) -> Answer
  ) async -> Answer? {
    switch transport {
    case .reader:
      guard organizationSerial == nil else { return nil }
      return await onReader(opener: opener, work)

    case .nearField:
      #if REFINEID_LOCAL_CARD && os(iOS)
        guard SupportedCardTransports.offersNearField else { return nil }
        OrganizationCardStore.synchronize()
        let kind = OrganizationCardStore.kind()
        let expected = organizationSerial
        guard permitsHold(kind: kind, operation: operation, expected: expected) else { return nil }
        guard let held = try? await NearFieldCardSession.open(showing: operation) else {
          return nil
        }
        defer { held.end() }
        let sheet = held.meter(operation)
        return await withCheckedContinuation { continuation in
          DispatchQueue.global(qos: .userInitiated).async {
            let answer = try? held.withCardSession { channel -> Answer? in
              answer(
                openedNearFieldOperations(over: channel, kind: kind, opener: opener),
                refused: opener.refused
              ) {
                operations in
                guard matchesOrganization(operations, expected: expected) else { return nil }
                sheet.advance()
                return work(operations)
              }
            }
            switch answer.flatMap(\.self) {
            case .some(let answered):
              if let broken = failedStep(answered) {
                sheet.fail(at: broken)
              } else {
                sheet.finish()
              }
              continuation.resume(returning: answered)

            case .none:
              sheet.fail(at: nil)
              continuation.resume(returning: nil)
            }
          }
        }
      #else
        return nil
      #endif
    }
  }

  /// Runs `work` on the card in an attached reader.
  internal static func onReader<Answer: Sendable>(
    _ work: @escaping @Sendable (CardOperations) -> Answer?
  ) async -> Answer? {
    let nested: Answer?? = await onReader(opener: .cardAccessNumber(nil), work)
    return nested.flatMap(\.self)
  }

  /// Establishes the first PACE channel while preserving a rejected CAN
  /// as a distinct, recoverable result.
  internal static func connectionOperations(
    over channel: SmartCardChannel,
    cardAccessNumber: String?
  ) throws -> CardOperations {
    let operations = CardOperations(channel: channel)
    do {
      try operations.selectCardApplication()
    } catch {
      return try openConnectionViaPace(
        over: channel,
        cardAccessNumber: cardAccessNumber,
        prefersEstonian2018: false
      )
    }
    if operations.resolvedNumbering == .estonian2018 {
      do {
        _ = try operations.readChipSerial()
      } catch let error where CardOperationError.requiresCanPace(error) {
        return try openConnectionViaPace(
          over: channel,
          cardAccessNumber: cardAccessNumber,
          prefersEstonian2018: true
        )
      } catch {
        throw ConnectionFailure.failed
      }
    }
    return operations
  }

  private static func openConnectionViaPace(
    over channel: SmartCardChannel,
    cardAccessNumber: String?,
    prefersEstonian2018: Bool
  ) throws -> CardOperations {
    guard
      let cardAccessNumber,
      let offered = CardAccessNumber(digits: cardAccessNumber)
    else {
      throw ConnectionFailure.wrongCardAccessNumber
    }
    do {
      let (_, secureOperations) = try CardOperations.openCanSecureChannel(
        over: channel,
        accessNumber: offered,
        prefersEstonian2018: prefersEstonian2018,
        diagnostic: nil
      )
      return secureOperations
    } catch PaceEstablishment.Failure.authenticationTokenMismatch {
      throw ConnectionFailure.wrongCardAccessNumber
    } catch PaceEstablishment.Failure.cardRejected(.authenticationFailed) {
      // A card may reject the terminal's final PACE token with
      // 6300 instead of returning its own token for local comparison.
      // Both outcomes mean the CAN-derived session keys did not match.
      throw ConnectionFailure.wrongCardAccessNumber
    } catch {
      throw ConnectionFailure.failed
    }
  }

  private static func onReader<Answer: Sendable>(
    opener: CardOpener<Answer>,
    _ operation: @escaping @Sendable (CardOperations) -> Answer
  ) async -> Answer? {
    guard let manager = TKSmartCardSlotManager.default else { return nil }
    let cards = await targetReaderCards(in: manager)
    guard !cards.isEmpty else { return nil }
    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        for candidate in cards {
          #if os(macOS)
            let contactlessSlotName: String? =
              if let atr = candidate.card.slot.atr?.bytes,
                AnswerToReset.indicatesContactlessInterface(bytes: atr)
              {
                candidate.card.slot.name
              } else {
                nil
              }
          #endif
          let answer = try? SmartCardChannel(candidate.card).withSession {
            channel -> Answer? in
            answer(
              openedOperations(over: channel, opener: opener), refused: opener.refused, operation)
          }
          #if os(macOS)
            if let contactlessSlotName {
              _ = SlotCardReset.resetCard(slotNamed: contactlessSlotName)
            }
          #endif
          if let value = answer.flatMap(\.self) {
            continuation.resume(returning: value)
            return
          }
        }
        continuation.resume(returning: nil)
      }
    }
  }

  /// A locally recovered identity is usable only through its original insertion.
  internal static func targetReaderCards(
    in manager: TKSmartCardSlotManager
  ) async -> [UncheckedCard] {
    let occupied = await CardSlotSearch.allOccupied(in: manager).filter { occupiedSlot in
      CardTransport.transport(forSlotNamed: occupiedSlot.name) == .reader
    }
    #if os(macOS)
      let (target, bound) = await MainActor.run { () -> (ReaderTarget, UncheckedCard?) in
        let selection = CardSelection.shared
        if let request = CardRequest.current {
          guard request.isCurrent else {
            return (.unchosen, nil)
          }
          if request.local == nil {
            guard let document = request.document,
              selection.requestDocument == document
            else { return (.unchosen, nil) }
            return (.unchosen, DocumentRegistry.shared.candidate(for: document))
          }
        }
        guard let local = selection.local else { return (selection.target, nil) }
        guard selection.activationTarget == .noActivation else { return (.unchosen, nil) }
        return (.unchosen, local.candidate())
      }
      if let bound { return [bound] }
    #else
      let target = ReaderTarget.anyReader
    #endif
    return occupied.compactMap { occupiedSlot in
      guard target.admits(slotNamed: occupiedSlot.name) else { return nil }
      return occupiedSlot.slot.makeSmartCard().map(UncheckedCard.init)
    }
  }

  internal static func selectedOperations(
    over channel: SmartCardChannel,
    cardAccessNumber: String?
  ) -> CardOperations? {
    let opener = CardOpener<Never>.cardAccessNumber(cardAccessNumber)
    guard case .opened(let operations) = openedOperations(over: channel, opener: opener) else {
      return nil
    }
    return operations
  }

  internal static func outcome(of error: Error) -> Outcome {
    switch error {
    case ActivationGateError.alreadyActivated:
      .alreadyActivated

    case CardOperationError.pinRejected(let remaining):
      .rejected(remaining: remaining)

    case CardOperationError.pinBlocked:
      .pinBlocked

    case CardOperationError.credentialInvalidated:
      .invalidated

    case CardOperationError.pinLengthRefused:
      .invalidEntry

    default:
      .failed
    }
  }
}
