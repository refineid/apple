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
  /// Outcome of one travel-document read attempt.
  internal struct ReadResult: Sendable {
    /// Parsed travel document data and cryptographic verification results.
    internal let document: TravelDocumentData

    /// Optional classified chip model name derived from the slot ATR.
    internal let modelName: String?
  }

  /// User-facing failure cases for reading a travel document.
  internal enum ReadError: LocalizedError, Sendable {
    /// PACE failed because the entered CAN did not match the chip.
    case accessKeyRejected

    /// The reader reported a card present, but it could not be powered or was mute.
    case cardMute

    /// Communication broke off while reading the chip.
    case communicationInterrupted

    /// The card does not expose eMRTD/PACE on the contact interface; NFC is required.
    case contactlessRequired

    /// No smart card or passport was detected in any attached reader.
    case noCardPresent

    /// The card has no ICAO Doc 9303 eMRTD application (for example EstEID 2025).
    case notTravelDocument

    /// Generic protocol or reader failure.
    case readFailed

    /// Localized explanation safe to show to the user.
    internal var errorDescription: String? {
      switch self {
      case .accessKeyRejected:
        String(localized: "The CAN did not match this document.")

      case .cardMute:
        String(
          localized:
            "The card or passport did not respond. Reposition it on the reader and try again.")

      case .communicationInterrupted:
        String(
          localized:
            "Connection to the document was interrupted. Hold it steady on the reader and try again."
        )

      case .contactlessRequired:
        String(
          localized:
            "Place the card on the contactless (NFC) reader to read travel document data."
        )

      case .noCardPresent:
        String(localized: "Place a FINEID card or Finnish passport on the reader and try again.")

      case .notTravelDocument:
        String(localized: "This card does not contain a travel document (eMRTD) application.")

      case .readFailed:
        String(localized: "Could not read the travel document. Check placement and try again.")
      }
    }
  }

  /// Brief settle pause after a PC/SC card reset before starting PACE.
  private static let postResetSettleSeconds: TimeInterval = 0.15

  /// Reads the travel document using the active platform's card reader or NFC
  /// antenna.
  internal static func read(accessNumber: CardAccessNumber) async throws(ReadError) -> ReadResult {
    #if REFINEID_LOCAL_CARD && os(iOS)
      if let readerResult = try await readFromAttachedReaderIfPresent(accessNumber: accessNumber) {
        return readerResult
      }
      return try await readOverIosNearField(accessNumber: accessNumber)
    #else
      guard
        let readerResult = try await readFromAttachedReaderIfPresent(accessNumber: accessNumber)
      else {
        throw .noCardPresent
      }
      return readerResult
    #endif
  }

  private static func readFromAttachedReaderIfPresent(
    accessNumber: CardAccessNumber
  ) async throws(ReadError) -> ReadResult? {
    guard let manager = TKSmartCardSlotManager.default else { return nil }
    let occupied = await CardSlotSearch.allOccupied(in: manager)
    guard !occupied.isEmpty else {
      if case .cardMute = await CardSlotSearch.diagnose(in: manager) {
        throw .cardMute
      }
      return nil
    }
    let ordered = sortPreferringContactless(occupied)
    var lastError: ReadError = .readFailed
    for entry in ordered {
      guard let smartCard = entry.slot.makeSmartCard() else { continue }
      let atrBytes = entry.slot.atr?.bytes
      let isContactless =
        atrBytes.map { AnswerToReset.indicatesContactlessInterface(bytes: $0) } ?? false
      let modelName = atrBytes.flatMap { Self.classifyModelName(atrBytes: $0) }
      do {
        let document = try await runSmartCardSession(
          smartCard: smartCard,
          slotName: entry.name,
          isContactless: isContactless,
          accessNumber: accessNumber
        )
        return ReadResult(document: document, modelName: modelName)
      } catch {
        lastError = error
      }
    }
    throw lastError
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
        #if os(macOS)
          // Start PACE from a clean card state (BSI TR-03110-3 section 2.4):
          // ctkd leaves contact FINEID cards inside the PKCS#15 applet.
          _ = SlotCardReset.resetCard(slotNamed: slotName)
          Thread.sleep(forTimeInterval: Self.postResetSettleSeconds)
        #endif
        defer {
          #if os(macOS)
            _ = SlotCardReset.resetCard(slotNamed: slotName)
          #endif
        }
        let sessionCard: TKSmartCard
        #if os(macOS)
          sessionCard =
            TKSmartCardSlotManager.default?.slotNamed(slotName)?.makeSmartCard()
            ?? wrappedCard.card
        #else
          sessionCard = wrappedCard.card
        #endif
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

      session.update(message: String(localized: "Reading travel document…"))
      let modelName = Self.classifyModelName(atrBytes: session.answerToReset)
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
      return ReadResult(document: document, modelName: modelName)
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

  private static func sortPreferringContactless(
    _ occupied: [(name: String, slot: TKSmartCardSlot)]
  ) -> [(name: String, slot: TKSmartCardSlot)] {
    occupied.sorted { lhs, rhs in
      let leftContactless =
        lhs.slot.atr.map { AnswerToReset.indicatesContactlessInterface(bytes: $0.bytes) } ?? false
      let rightContactless =
        rhs.slot.atr.map { AnswerToReset.indicatesContactlessInterface(bytes: $0.bytes) } ?? false
      return leftContactless && !rightContactless
    }
  }

  private static func classifyModelName(atrBytes: Data) -> String? {
    if let parsed = AnswerToReset(bytes: atrBytes),
      let model = FineidCardModel.classify(answerToReset: parsed)
    {
      return model.displayName
    }
    return CardTypeIdentification.identify(answerToReset: atrBytes)?.name
  }

  private static func classifyError(_ error: any Error, isContactless: Bool) -> ReadError {
    if let cardError = error as? CardOperationError {
      if cardError == .travelDocumentNotPresent {
        return .notTravelDocument
      }
      if cardError == .exchangeUnanswered || cardError == .sessionUnavailable {
        return .communicationInterrupted
      }
    }
    if let paceFailure = error as? PaceEstablishment.Failure {
      switch paceFailure {
      case .authenticationTokenMismatch, .cardRejected(.authenticationFailed):
        return .accessKeyRejected

      case .cardAccessUnreadable, .noSupportedSuite:
        return isContactless ? .notTravelDocument : .contactlessRequired

      case .cardRejected:
        return isContactless ? .readFailed : .contactlessRequired

      default:
        return .readFailed
      }
    }
    if let transportError = error as? SmartCardChannel.TransportError,
      transportError == .responseTimedOut
    {
      return .communicationInterrupted
    }
    return .readFailed
  }
}
