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
  /// An image added to a local presentation requires the original signed inventory.
  internal enum Payload: Sendable {
    case details
    case image(TravelDocumentMedia.Item, securityObject: Data, storedAccess: StoredAccess? = nil)
    case requested(
      TravelDocumentSelection, passport: TravelDocumentModel.Passport?, storedAccess: StoredAccess?)
    case storedDetails(StoredAccess)

    internal var storedAccess: StoredAccess? {
      switch self {
      case .storedDetails(let permission):
        permission
      case .image(_, _, let permission), .requested(_, _, let permission):
        permission
      case .details:
        nil
      }
    }

    internal var selection: TravelDocumentSelection {
      switch self {
      case .details, .storedDetails:
        []
      case .image(let item, _, _):
        item.selection
      case .requested(let fields, _, _):
        fields
      }
    }

    internal var antenna: DocumentRegistry.Antenna? {
      guard case .requested(_, let passport?, _) = self else { return nil }
      return passport.antenna
    }

    internal var expectedSecurityObject: Data? {
      switch self {
      case .image(_, let sod, _):
        sod
      case .requested(_, let passport, _):
        passport?.securityObject
      case .details, .storedDetails:
        nil
      }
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

    /// A later media request inherits the authorization of this read.
    internal let storedAccess: StoredAccess?

    /// The accepted count of this read only, excluding later image reads.
    internal var terminal: TravelDocumentProgress?
  }

  @TaskLocal internal static var detected: (@Sendable () async throws -> Void)?

  /// Brief settle pause after a PC/SC card reset before starting PACE.
  private static let postResetSettleSeconds: TimeInterval = 0.15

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
      access: accessNumber, storedAccess: payload.storedAccess, selection: payload.selection,
      expectedCertificate: expectedCertificate,
      expectedSecurityObject: payload.expectedSecurityObject,
      progress: progress, antenna: payload.antenna)
    do {
      let result = try await withTaskCancellationHandler {
        #if REFINEID_LOCAL_CARD && os(iOS)
          if case .requested(_, let passport?, _) = payload {
            guard case .nearField = source else { throw ReadError.noCardPresent }
            return try await TravelDocumentModel.shared.duringBoundRead(
              lifetime: passport.lifetime, request: request
            ) {
              try await perform(request, source: source)
            }
          }
        #endif
        return try await perform(request, source: source)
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
    if let permission = request.storedAccess, !permission.matches(source) {
      throw .noCardPresent
    }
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
    try request.checkAccess(answerToReset: atrBytes)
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
        do {
          let sessionCard = try request.prepareReader {
            preparedCard(wrappedCard.card, slotName: slotName)
          }
          defer {
            #if os(macOS)
              if sessionCard.isValid, request.storedAccess?.isCurrent != false {
                _ = SlotCardReset.resetCard(slotNamed: slotName)
              }
            #endif
          }
          let document = try SmartCardChannel(sessionCard).withSession { channel in
            guard wrappedCard.card.isValid, sessionCard.isValid else {
              throw ReadError.noCardPresent
            }
            return try request.read(
              channel, answerToReset: sessionCard.slot.atr?.bytes, message: nil)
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
      guard request.isActive else { throw .noCardPresent }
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
        access: access, storedAccess: nil, selection: Payload.details.selection,
        expectedCertificate: nil, expectedSecurityObject: nil, progress: { _ in () })
      return try await TravelDocumentModel.shared.duringBoundRead(
        lifetime: lifetime, request: request
      ) {
        try await withTaskCancellationHandler {
          try await readDetected(request, in: session)
        } onCancel: {
          request.cancelled.withLock { $0 = true }
        }
      }
    }

    private static func readDetected(
      _ request: Request, in session: NearFieldCardSession
    ) async throws(ReadError) -> ReadResult {
      try request.checkAccess(answerToReset: session.answerToReset)

      do {
        try Task.checkCancellation()
        let status = NearFieldMeter.Document(session.answerToReset).title
        session.update(message: NearFieldMeter.travel(status, received: 0))
        try await detected?()
        try Task.checkCancellation()
      } catch {
        throw .communicationInterrupted
      }
      let outcome: Result<Capture, ReadError> = await withCheckedContinuation {
        continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let document = try session.withCardSession(waits: .nearField, sheet: nil) { channel in
              try request.read(
                channel, answerToReset: session.answerToReset, message: session.update(message:))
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
