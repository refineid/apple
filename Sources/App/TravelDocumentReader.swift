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

  /// An image added to a local presentation requires the original signed inventory.
  internal enum Payload: Sendable {
    case details
    case image(TravelDocumentMedia.Item, securityObject: Data)
    case requested(TravelDocumentSelection)

    internal var selection: TravelDocumentSelection {
      switch self {
      case .details:
        []
      case .image(let item, _):
        item.selection
      case .requested(let fields):
        fields
      }
    }

    internal var expectedSecurityObject: Data? {
      guard case .image(_, let sod) = self else { return nil }
      return sod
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

  @TaskLocal internal static var detected: (@Sendable () async throws -> Void)?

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
    source: ReadSource,
    payload: Payload,
    expectedCertificate: Data?,
    progress: @escaping @Sendable (TravelDocumentProgress) -> Void
  ) async throws(ReadError) -> ReadResult {
    guard !Task.isCancelled, await !DemoMode.shared.isActive else { throw .noCardPresent }
    let request = Request(
      access: accessNumber, selection: payload.selection,
      expectedCertificate: expectedCertificate,
      expectedSecurityObject: payload.expectedSecurityObject,
      progress: progress)
    do {
      let result = try await withTaskCancellationHandler {
        try await perform(request, source: source)
      } onCancel: {
        request.cancelled.withLock { $0 = true }
      }
      try Task.checkCancellation()
      return result
    } catch let failure as ReadError {
      throw failure
    } catch {
      throw .communicationInterrupted
    }
  }

  private static func perform(
    _ request: Request, source: ReadSource
  ) async throws(ReadError) -> ReadResult {
    #if REFINEID_LOCAL_CARD && os(iOS)
      if case .nearField = source {
        return try await readOverIosNearField(request)
      }
      await RappReaderSessionHolder.shared.yield()
    #endif
    guard case .readerSlot(let slotName, let documentID) = source,
      let candidate = await DocumentRegistry.shared.candidate(for: documentID),
      candidate.card.slot.name == slotName
    else { throw .noCardPresent }
    let smartCard = candidate.card
    let atrBytes = smartCard.slot.atr?.bytes
    if let atrBytes, FineidCardModel.refusesCanTravelDocument(answerToReset: atrBytes) {
      throw .notTravelDocument
    }
    let capture = try await runSmartCardSession(
      smartCard: smartCard,
      slotName: slotName,
      isContactless: atrBytes.map { AnswerToReset.indicatesContactlessInterface(bytes: $0) }
        ?? false,
      request: request)
    let binding = await DocumentRegistry.shared.bindings[slotName]
    return try request.accept(capture, source: source, binding: binding)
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
    request: Request
  ) async throws(ReadError) -> Capture {
    let wrappedCard = CardMaintenance.UncheckedCard(smartCard)
    let outcome: Result<Capture, ReadError> = await withCheckedContinuation {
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
            try request.read(channel, message: nil)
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
      _ request: Request
    ) async throws(ReadError) -> ReadResult {
      let session: NearFieldCardSession
      do {
        session = try await NearFieldCardSession.open(message: NearFieldMeter.travelOpening)
      } catch NearFieldCardSession.Failure.dismissed {
        throw .communicationInterrupted
      } catch {
        throw .noCardPresent
      }
      defer { session.end() }
      return try await readDetected(request, in: session)
    }

    /// Reuse the NFC field the setup sheet already owns.
    @MainActor
    internal static func passportDetails(
      access: CardAccessNumber, in session: NearFieldCardSession, lifetime: UUID
    ) async throws -> ReadResult {
      let request = Request(
        access: access, selection: Payload.details.selection,
        expectedCertificate: nil, expectedSecurityObject: nil, progress: { _ in () })
      let cancel: @Sendable () -> Void = { request.cancelled.withLock { $0 = true } }
      return try await TravelDocumentModel.shared.duringSetupRead(
        lifetime: lifetime, cancel: cancel
      ) {
        try await withTaskCancellationHandler {
          try await readDetected(request, in: session)
        } onCancel: {
          cancel()
        }
      }
    }

    private static func readDetected(
      _ request: Request, in session: NearFieldCardSession
    ) async throws(ReadError) -> ReadResult {
      if FineidCardModel.refusesCanTravelDocument(answerToReset: session.answerToReset) {
        throw .notTravelDocument
      }

      do {
        try await detected?()
        try Task.checkCancellation()
      } catch {
        throw .communicationInterrupted
      }
      session.update(message: NearFieldMeter.travel(NearFieldMeter.detected, received: 0))
      let outcome: Result<Capture, ReadError> = await withCheckedContinuation {
        continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let document = try session.withCardSession(waits: .nearField, sheet: nil) { channel in
              try request.read(channel, message: session.update(message:))
            }
            continuation.resume(returning: .success(document))
          } catch {
            continuation.resume(returning: .failure(Self.classifyError(error, isContactless: true)))
          }
        }
      }
      let result = try request.accept(outcome.get(), source: .nearField, binding: nil)
      session.update(message: NearFieldMeter.travelComplete)
      return result
    }
  #endif
}
