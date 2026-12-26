// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation

/// Reads ICAO Doc 9303 travel document data (`EF.DG1`, `EF.DG2`, `EF.DG7`,
/// optional `EF.DG11`/`EF.DG12`, `EF.SOD`, `EF.DG14` CA, `EF.DG15` AA) over a
/// desktop PC/SC reader (contactless or contact) or iOS near-field antenna.
///
/// Resets desktop contactless slots on exit so subsequent operations start from
/// a clean card state. Never logs credentials or holder data.
internal enum TravelDocumentReader {
  /// Whether an attached card may safely be probed with stored CAN candidates.
  internal enum AutoReadPolicy: Equatable, Sendable {
    /// Positively recognized CAN-PACE travel-document card or passport.
    case allowStoredCan

    /// Card is known from its ATR to have no CAN-authenticated eMRTD (for
    /// example an organizational card whose PACE uses PIN/PUK).
    case blockedNotTravelDocument

    /// Card is absent or unrecognized: never send stored CANs automatically.
    case requireManualCan

    /// Evaluates only the ATRs captured from slots admitted by the reader target.
    internal static func evaluate(answerToResets: [Data]) -> Self {
      var sawAllowlistedCanCard = false
      var sawBlockedCard = false
      for atrBytes in answerToResets {
        if FineidCardModel.refusesCanTravelDocument(answerToReset: atrBytes) {
          sawBlockedCard = true
          continue
        }
        if let parsed = AnswerToReset(bytes: atrBytes),
          let model = FineidCardModel.classify(answerToReset: parsed),
          DocumentKind(model: model).capabilities.supportsCanTravelDocument
        {
          sawAllowlistedCanCard = true
        }
      }
      if sawAllowlistedCanCard {
        return .allowStoredCan
      }
      return sawBlockedCard ? .blockedNotTravelDocument : .requireManualCan
    }
  }

  /// The reader connection that produced a document.
  internal enum ReadSource: Sendable {
    case nearField
    case readerSlot(String, DocumentID)

    internal var slotName: String? {
      guard case .readerSlot(let name, _) = self else { return nil }
      return name
    }
  }

  /// Outcome of one travel-document read attempt.
  internal struct ReadResult: Sendable {
    /// Parsed travel document data and cryptographic verification results.
    internal let document: TravelDocumentData

    /// The source of this captured result.
    internal let source: ReadSource
  }

  /// Brief settle pause after a PC/SC card reset before starting PACE.
  private static let postResetSettleSeconds: TimeInterval = 0.15

  /// Only the selected insertion can authorize a stored CAN attempt.
  @MainActor
  internal static func attachedCardAutoReadPolicy(
    slotName: String?, registry: DocumentRegistry
  ) -> AutoReadPolicy {
    guard let slotName, let insertion = registry.insertions[slotName],
      let bytes = insertion.observation.answerToReset
    else { return .requireManualCan }
    #if os(iOS)
      // A passport requires its own CAN, even after an identity card used this slot.
      if insertion.observation.cardModel == .finnishPassport { return .requireManualCan }
    #endif
    return AutoReadPolicy.evaluate(answerToResets: [bytes])
  }

  /// A bound reader read cannot fall through to a different reader or the phone antenna.
  internal static func read(
    accessNumber: CardAccessNumber,
    slotName: String?,
    documentID: DocumentID?
  ) async throws(ReadError) -> ReadResult {
    #if REFINEID_LOCAL_CARD && os(iOS)
      if slotName == nil, documentID == nil {
        return try await readOverIosNearField(accessNumber: accessNumber)
      }
    #endif
    guard let slotName, let documentID,
      let candidate = await DocumentRegistry.shared.candidate(for: documentID),
      candidate.card.slot.name == slotName
    else { throw .noCardPresent }
    let smartCard = candidate.card
    let atrBytes = smartCard.slot.atr?.bytes
    if let atrBytes, FineidCardModel.refusesCanTravelDocument(answerToReset: atrBytes) {
      throw .notTravelDocument
    }
    let document = try await runSmartCardSession(
      smartCard: smartCard,
      slotName: slotName,
      isContactless: atrBytes.map { AnswerToReset.indicatesContactlessInterface(bytes: $0) }
        ?? false,
      accessNumber: accessNumber)
    return ReadResult(document: document, source: .readerSlot(slotName, documentID))
  }

  /// Keep the original handle through a desktop reset to detect a replacement.
  private static func preparedCard(_ card: TKSmartCard, slotName: String) -> TKSmartCard? {
    guard card.isValid else { return nil }
    #if os(macOS)
      _ = SlotCardReset.resetCard(slotNamed: slotName)
      Thread.sleep(forTimeInterval: Self.postResetSettleSeconds)
      guard let session = card.slot.makeSmartCard(), card.isValid else { return nil }
      return session
    #else
      return card
    #endif
  }

  private static func runSmartCardSession(
    smartCard: TKSmartCard,
    slotName: String,
    isContactless: Bool,
    accessNumber: CardAccessNumber
  ) async throws(ReadError) -> TravelDocumentData {
    let wrappedCard = CardMaintenance.UncheckedCard(smartCard)
    let outcome: Result<TravelDocumentData, ReadError> = await withCheckedContinuation {
      continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        guard let sessionCard = preparedCard(wrappedCard.card, slotName: slotName) else {
          continuation.resume(returning: .failure(.noCardPresent))
          return
        }
        defer {
          #if os(macOS)
            if sessionCard.isValid { _ = SlotCardReset.resetCard(slotNamed: slotName) }
          #endif
        }
        do {
          let document = try SmartCardChannel(sessionCard).withSession { channel in
            try Self.readOverChannel(channel, accessNumber: accessNumber)
          }
          continuation.resume(returning: .success(document))
        } catch {
          continuation.resume(
            returning: .failure(Self.classifyError(error, isContactless: isContactless)))
        }
      }
    }
    return try outcome.get()
  }

  #if REFINEID_LOCAL_CARD && os(iOS)
    private static func readOverIosNearField(
      accessNumber: CardAccessNumber
    ) async throws(ReadError) -> ReadResult {
      let session: NearFieldCardSession
      do {
        session = try await NearFieldCardSession.open(
          message: String(localized: "Hold your passport or ID card against the phone."),
          onPromptNeeded: {
            Task { @MainActor in
              UISoundLibrary.play(named: "Handoff-EncoreInfinitum")
            }
          }
        )
      } catch NearFieldCardSession.Failure.dismissed {
        throw .communicationInterrupted
      } catch {
        throw .noCardPresent
      }
      defer { session.end() }

      if FineidCardModel.refusesCanTravelDocument(answerToReset: session.answerToReset) {
        throw .notTravelDocument
      }

      session.update(message: String(localized: "Reading travel document…"))
      let outcome: Result<TravelDocumentData, ReadError> = await withCheckedContinuation {
        continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let document = try session.withCardSession(waits: .nearField) { channel in
              try Self.readOverChannel(channel, accessNumber: accessNumber)
            }
            continuation.resume(returning: .success(document))
          } catch {
            continuation.resume(returning: .failure(Self.classifyError(error, isContactless: true)))
          }
        }
      }
      let document = try outcome.get()
      session.update(message: String(localized: "Travel document read."))
      return ReadResult(document: document, source: .nearField)
    }
  #endif

  private static func readOverChannel(
    _ channel: any CardChannel,
    accessNumber: CardAccessNumber
  ) throws -> TravelDocumentData {
    try? CardOperations(channel: channel).selectMainFile()
    let secureChannel = try CardOperations.openTravelDocumentChannel(
      over: channel,
      password: PacePassword(cardAccessNumber: accessNumber)
    )
    return try CardOperations.readTravelDocument(over: secureChannel)
  }

}
