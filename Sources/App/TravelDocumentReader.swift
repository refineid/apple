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
  }

  /// Outcome of one travel-document read attempt.
  internal struct ReadResult: Sendable {
    /// Parsed travel document data and cryptographic verification results.
    internal let document: TravelDocumentData

    /// Optional classified chip model name derived from the slot ATR.
    internal let modelName: String?

    /// Reader slot name on desktop, or nil when read over iOS near-field.
    internal let slotName: String?
  }

  /// Brief settle pause after a PC/SC card reset before starting PACE.
  private static let postResetSettleSeconds: TimeInterval = 0.15

  /// Inspects attached readers' ATRs with zero card I/O to decide whether
  /// stored CAN candidates may safely be tried automatically.
  ///
  /// Organizational cards authenticate PACE with PIN/PUK instead of a CAN, so
  /// a stored CAN must never be tried against them or against unrecognized cards.
  internal static func attachedCardAutoReadPolicy() async -> AutoReadPolicy {
    await attachedCardAutoReadPolicy(slotName: nil)
  }

  /// Inspects either one named reader slot or all occupied slots with zero
  /// card I/O to decide whether stored CAN candidates may safely be tried.
  internal static func attachedCardAutoReadPolicy(slotName: String?) async -> AutoReadPolicy {
    guard let manager = TKSmartCardSlotManager.default else {
      return .requireManualCan
    }
    let allOccupied = await CardSlotSearch.allOccupied(in: manager)
    let occupied =
      if let slotName {
        allOccupied.filter { $0.name == slotName }
      } else {
        allOccupied
      }
    guard !occupied.isEmpty else {
      return .requireManualCan
    }
    var sawAllowlistedCanCard = false
    var sawBlockedCard = false
    for entry in occupied {
      guard let atrBytes = entry.slot.atr?.bytes else { continue }
      if FineidCardModel.refusesCanTravelDocument(answerToReset: atrBytes) {
        sawBlockedCard = true
        continue
      }
      if let parsed = AnswerToReset(bytes: atrBytes),
        let model = FineidCardModel.classify(answerToReset: parsed),
        model.supportsCanTravelDocument
      {
        sawAllowlistedCanCard = true
      }
    }
    if sawAllowlistedCanCard {
      return .allowStoredCan
    }
    return sawBlockedCard ? .blockedNotTravelDocument : .requireManualCan
  }

  /// Reads the travel document using the active platform's card reader or NFC
  /// antenna.
  internal static func read(accessNumber: CardAccessNumber) async throws(ReadError) -> ReadResult {
    try await read(accessNumber: accessNumber, slotName: nil)
  }

  /// Reads the travel document from a specific desktop reader slot (when
  /// `slotName` is non-nil) or from the preferred attached reader / iOS NFC.
  internal static func read(
    accessNumber: CardAccessNumber,
    slotName: String?
  ) async throws(ReadError) -> ReadResult {
    #if REFINEID_LOCAL_CARD && os(iOS)
      if let readerResult = try await readFromAttachedReaderIfPresent(
        accessNumber: accessNumber, slotName: slotName)
      {
        return readerResult
      }
      return try await readOverIosNearField(accessNumber: accessNumber)
    #else
      guard
        let readerResult = try await readFromAttachedReaderIfPresent(
          accessNumber: accessNumber, slotName: slotName)
      else {
        throw .noCardPresent
      }
      return readerResult
    #endif
  }

  private static func readFromAttachedReaderIfPresent(
    accessNumber: CardAccessNumber,
    slotName: String?
  ) async throws(ReadError) -> ReadResult? {
    guard let manager = TKSmartCardSlotManager.default else { return nil }
    let allOccupied = await CardSlotSearch.allOccupied(in: manager)
    let occupied =
      if let slotName {
        allOccupied.filter { $0.name == slotName }
      } else {
        allOccupied
      }
    guard !occupied.isEmpty else {
      if slotName == nil, case .cardMute = await CardSlotSearch.diagnose(in: manager) {
        throw .cardMute
      }
      return nil
    }
    let ordered = sortPreferringContactless(occupied)
    var lastError: ReadError = .readFailed
    for entry in ordered {
      let atrBytes = entry.slot.atr?.bytes
      if let atrBytes, FineidCardModel.refusesCanTravelDocument(answerToReset: atrBytes) {
        lastError = .notTravelDocument
        continue
      }
      guard let smartCard = entry.slot.makeSmartCard() else { continue }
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
        return ReadResult(document: document, modelName: modelName, slotName: entry.name)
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

      if FineidCardModel.refusesCanTravelDocument(answerToReset: session.answerToReset) {
        throw .notTravelDocument
      }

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
      return ReadResult(document: document, modelName: modelName, slotName: nil)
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
}
