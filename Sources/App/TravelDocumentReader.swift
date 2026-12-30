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
  @TaskLocal internal static var detected: (@Sendable () async throws -> Void)?

  /// Brief settle pause after a PC/SC card reset before starting PACE.
  private static let postResetSettleSeconds: TimeInterval = 0.15

  /// A bound reader read cannot fall through to a different reader or the phone antenna.
  @MainActor
  internal static func read(
    accessNumber: CardAccessNumber,
    target: Target,
    payload: Payload,
    expectedCertificate: Data?,
    progress: @escaping @Sendable (TravelDocumentProgress) -> Void
  ) async throws(ReadError) -> ReadResult {
    guard !Task.isCancelled, !DemoMode.shared.isActive else { throw .noCardPresent }
    let source = target.source
    let request = Request(
      access: accessNumber, storedAccess: payload.storedAccess, selection: payload.selection,
      expectedCertificate: expectedCertificate,
      expectedSecurityObject: payload.expectedSecurityObject,
      progress: progress, antenna: payload.antenna,
      readerGuard: ReaderGuard(target.pairedRoute, registry: .shared),
      lease: target.borrowedFrom?.lease,
      isDisclosure: target.pairedRoute != nil || payload.isRequested)
    do {
      let result = try await withTaskCancellationHandler {
        #if REFINEID_LOCAL_CARD && os(iOS)
          if case .requested(_, let passport?, _) = payload {
            guard case .nearField = source else { throw ReadError.noCardPresent }
            return try await TravelDocumentModel.shared.duringBoundRead(
              lifetime: passport.lifetime, request: request
            ) {
              try await perform(request, target: target)
            }
          }
        #endif
        return try await perform(request, target: target)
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

  @MainActor
  private static func perform(
    _ request: Request, target: Target
  ) async throws(ReadError) -> ReadResult {
    let source = target.source
    if let permission = request.storedAccess, !permission.matches(source) {
      throw .noCardPresent
    }
    #if REFINEID_LOCAL_CARD && os(iOS)
      if case .nearField = source {
        return try await readOverIosNearField(request)
      }
      let result: Result<ReadResult, ReadError>? =
        await RappReaderSessionHolder.shared.withLocalReader { _ in
          do throws(ReadError) {
            return .success(try await readAttached(request, target: target))
          } catch {
            return .failure(error)
          }
        }
      guard let result else { throw .communicationInterrupted }
      return try result.get()
    #else
      return try await readAttached(request, target: target)
    #endif
  }

  @MainActor
  private static func readAttached(
    _ request: Request, target: Target
  ) async throws(ReadError) -> ReadResult {
    let source = target.source
    guard case .readerSlot(let slotName, let documentID) = source,
      let attachment = DocumentRegistry.shared.travelAttachment(for: source),
      let candidate = DocumentRegistry.shared.candidate(for: documentID),
      candidate.card.slot.name == slotName, candidate.card.isValid,
      candidate.card.slot.state == .validCard
    else { throw .noCardPresent }
    let smartCard = candidate.card
    let atrBytes = smartCard.slot.atr?.bytes
    try request.checkAccess(answerToReset: atrBytes)
    try target.checkBorrowedAccess(request.access, on: attachment)
    if let cached = try reuse(
      request, source: source, attachment: attachment, registry: .shared)
    {
      return cached
    }
    #if os(macOS)
      guard attachment.beginReset() else { throw .communicationInterrupted }
    #endif
    do {
      let outcome = await runSmartCardSession(
        smartCard: smartCard,
        source: source,
        request: request)
      #if os(macOS)
        // The worker has settled the slot even when the read failed.
        attachment.endReset {
          CardPresence.shared.reconcileReaderInsertions()
          return smartCard.isValid && smartCard.slot.state == .validCard
        }
      #endif
      return try complete(
        request, capture: outcome.get(), source: source, attachment: attachment, registry: .shared)
    } catch ReadError.accessKeyRejected {
      attachment.refused(request.access)
      throw .accessKeyRejected
    }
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
    source: ReadSource,
    request: Request
  ) async -> Result<Capture, ReadError> {
    guard let slotName = source.slotName else { return .failure(.noCardPresent) }
    let wrappedCard = CardMaintenance.UncheckedCard(smartCard)
    return await withCheckedContinuation {
      continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let result: Result<Capture, ReadError>
        do {
          let sessionCard = try request.prepareReader {
            preparedCard(wrappedCard.card, slotName: slotName)
          }
          defer {
            #if os(macOS)
              if sessionCard.isValid, request.ownsReader,
                SlotCardReset.resetCard(slotNamed: slotName)
              {
                Thread.sleep(forTimeInterval: Self.postResetSettleSeconds)
              }
            #endif
          }
          let document = try SmartCardChannel(sessionCard).withSession { channel in
            guard wrappedCard.card.isValid, sessionCard.isValid else {
              throw ReadError.noCardPresent
            }
            return try request.read(
              channel, via: source, answerToReset: sessionCard.slot.atr?.bytes, message: nil)
          }
          result = .success(document)
        } catch {
          result = .failure(Self.classifyError(error))
        }
        // The exit reset belongs to this operation, including its settling interval.
        continuation.resume(returning: result)
      }
    }
  }

  #if REFINEID_LOCAL_CARD && os(iOS)
    @MainActor
    private static func readOverIosNearField(
      _ request: Request
    ) async throws(ReadError) -> ReadResult {
      guard request.isActive else { throw .noCardPresent }
      var request = request
      let registry = DocumentRegistry.shared
      if let leaf = request.expectedCertificate,
        let selected = registry.antennaRegistration(on: registry.sessionRoute),
        selected.registration.numbering == .citizen, selected.registration.certificate == leaf
      {
        request.registration = selected
      }
      let session: NearFieldCardSession
      do {
        session = try await NearFieldCardSession.open(message: NearFieldMeter.travelOpening)
      } catch NearFieldCardSession.Failure.dismissed {
        #if DEBUG
          AppTrace.append(Task.isCancelled ? "travel: scan cancelled" : "travel: sheet dismissed")
        #endif
        throw .communicationInterrupted
      } catch let failure as NearFieldCardSession.Failure {
        throw .nearField(failure)
      } catch {
        throw .readFailed
      }
      defer { session.end() }
      let result = try await readDetected(request, in: session)
      guard request.isActive, request.registration?.isCurrent != false else {
        throw .noCardPresent
      }
      return result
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
                channel, via: .nearField, answerToReset: session.answerToReset,
                message: session.update(message:))
            }
            continuation.resume(returning: .success(document))
          } catch {
            continuation.resume(returning: .failure(Self.classifyError(error)))
          }
        }
      }
      let result = try request.accept(outcome.get(), source: .nearField, binding: nil)
      #if DEBUG
        ExtensionTrace.record("travel: data accepted")
      #endif
      session.update(message: NearFieldMeter.travelComplete)
      return result
    }
  #endif
}
