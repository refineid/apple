// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import os

extension TravelDocumentReader {
  /// A paired phone additionally requires its original route throughout the read.
  internal struct Target: Sendable {
    internal let source: ReadSource
    internal let pairedRoute: CardSessionRoute?
    internal var borrowedFrom: ReaderAttachment.Borrow?

    /// A queued read can outlive a refusal on the same insertion.
    @MainActor
    internal func checkBorrowedAccess(
      _ number: CardAccessNumber, on current: ReaderAttachment
    ) throws(ReadError) {
      guard let borrowedFrom else { return }
      guard borrowedFrom.attachment === current, current.isCurrent else { throw .noCardPresent }
      guard borrowedFrom.lease.isCurrent,
        current.accessNumber?.refusalFingerprint == number.refusalFingerprint
      else {
        throw .accessKeyRejected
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

  /// The paired phone route can be withdrawn before cancellation reaches the worker.
  internal struct ReaderGuard: Sendable {
    private let monitor: CardSessionRoute.Monitor
    private let route: CardSessionRoute

    internal var isCurrent: Bool { monitor.permits(route) }

    @MainActor
    internal init?(_ selection: CardSessionRoute?, registry: DocumentRegistry) {
      guard let selection, selection.usesReader else { return nil }
      monitor = registry.routeMonitor
      route = selection
    }
  }

  private struct ReadChannel: CardChannel {
    let source: any CardChannel
    let request: Request

    var readChunkLength: ReadChunkLength { source.readChunkLength }

    func transmit(_ payload: Data) throws -> Data {
      guard request.isActive
      else { throw CancellationError() }
      return try source.transmit(payload)
    }
  }

  /// Successful reads await the final reader binding and cancellation checks.
  internal struct Capture: Sendable {
    internal let document: TravelDocumentData
    internal let terminal: TravelDocumentProgress
  }

  internal struct Request: Sendable {
    internal let access: CardAccessNumber
    internal let storedAccess: StoredAccess?
    internal let selection: TravelDocumentSelection
    internal let expectedCertificate: Data?
    internal let expectedSecurityObject: Data?
    internal let progress: @Sendable (TravelDocumentProgress) -> Void
    internal let cancelled = OSAllocatedUnfairLock(initialState: false)
    internal var antenna: DocumentRegistry.Antenna?
    internal var readerGuard: ReaderGuard?
    internal var lease: ReaderAttachment.AccessLease?
    internal var isDisclosure = false
    #if REFINEID_LOCAL_CARD && os(iOS)
      internal var registration: DocumentRegistry.AntennaRegistration?
    #endif

    /// The original reader can still be reset after cancelling data reads.
    internal var ownsReader: Bool {
      storedAccess?.isCurrent != false && readerGuard?.isCurrent != false
    }

    internal var isActive: Bool {
      #if REFINEID_LOCAL_CARD && os(iOS)
        guard registration?.isRouteCurrent != false else { return false }
      #endif
      return !cancelled.withLock { $0 } && ownsReader && antenna?.isCurrent != false
        && lease?.isCurrent != false
    }

    /// Look up the selected generation at acceptance, outside the per-command loop.
    private var canAccept: Bool {
      #if REFINEID_LOCAL_CARD && os(iOS)
        guard registration?.isCurrent != false else { return false }
      #endif
      return !Task.isCancelled && isActive
    }

    /// Check on the worker queue before the desktop reader can be reset.
    internal func prepareReader<Card>(_ prepare: () -> Card?) throws(ReadError) -> Card {
      guard !cancelled.withLock({ $0 }) else { throw .communicationInterrupted }
      guard isActive, let card = prepare(), isActive else { throw .noCardPresent }
      return card
    }

    /// Check again inside the session, after any reader reset and before
    /// the first card operation.
    ///
    /// Stored access cannot fall back to manual.
    internal func checkAccess(answerToReset bytes: Data?) throws(ReadError) {
      guard antenna?.isCurrent != false, readerGuard?.isCurrent != false,
        lease?.isCurrent != false
      else {
        throw .noCardPresent
      }
      if let storedAccess {
        try storedAccess.check(answerToReset: bytes)
      } else if let bytes {
        switch FineidCardModel.travelAccess(answerToReset: bytes) {
        case .invalidFrame:
          throw .communicationInterrupted
        case .blocked:
          throw .notTravelDocument
        case .manual, .recognized:
          break
        }
      }
    }

    private func diagnosticChannel(_ source: any CardChannel) -> any CardChannel {
      #if DEBUG && REFINEID_LOCAL_CARD && os(iOS)
        if DebugLaunchModes.selected() == .nfcImageCheck { return DebugNfcReadCheck(source) }
      #endif
      return source
    }

    private func certificateMatch(
      via route: ReadSource, on secure: SecureMessagingChannel, answerToReset: Data?
    ) throws -> CardOperations.TravelCertificate? {
      #if REFINEID_LOCAL_CARD && os(iOS)
        if case .nearField = route {
          secure.enableExtendedTravelImages()
          if let registration {
            guard registration.isCurrent,
              registration.registration.certificate == expectedCertificate
            else { throw ReadError.noCardPresent }
            if let answerToReset,
              case .recognized(let model, _) = FineidCardModel.travelAccess(
                answerToReset: answerToReset), model != .finnishPassport
            {
              return .registered(registration.registration)
            }
          }
        }
      #endif
      return expectedCertificate.map(CardOperations.TravelCertificate.exact)
    }

    internal func read(
      _ source: any CardChannel,
      via route: ReadSource,
      answerToReset: Data?,
      message: ((String) -> Void)?
    ) throws -> Capture {
      try checkAccess(answerToReset: answerToReset)
      guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
      let channel = diagnosticChannel(ReadChannel(source: source, request: self))
      // PACE selects the master file on a fresh antenna session. Preserve
      // the preliminary reset on an attached reader following eID use.
      if case .readerSlot = route { try? CardOperations(channel: channel).selectMainFile() }
      let secure = try CardOperations.openTravelDocumentChannel(
        over: channel, password: PacePassword(cardAccessNumber: access))
      #if DEBUG
        if message != nil { ExtensionTrace.record("travel: secure channel ready") }
      #endif
      let match = try certificateMatch(via: route, on: secure, answerToReset: answerToReset)
      guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
      let status = NearFieldMeter.Document(answerToReset).title
      var lastPercentage: Int?
      var finalProgress: TravelDocumentProgress?
      let document = try CardOperations.readTravelDocument(
        over: secure, selection: selection, expectedSecurityObject: expectedSecurityObject,
        expectedCertificate: match
      ) { event in
        guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
        guard event.percentage != lastPercentage else { return }
        lastPercentage = event.percentage
        if event.accepted == event.total {
          finalProgress = event
        } else {
          message?(NearFieldMeter.travel(status, received: event.percentage))
          progress(event)
        }
      }
      guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
      guard let finalProgress else { throw ReadError.communicationInterrupted }
      return Capture(document: document, terminal: finalProgress)
    }

    /// Publish the final count only for the accepted read on its original route.
    internal func accept(
      _ capture: Capture, source: ReadSource, binding: DocumentID?
    ) throws(ReadError) -> ReadResult {
      if let storedAccess, !storedAccess.matches(source) { throw .noCardPresent }
      if case .readerSlot(_, let identifier) = source, binding != identifier {
        throw .noCardPresent
      }
      guard canAccept else {
        throw .communicationInterrupted
      }
      progress(capture.terminal)
      guard canAccept else {
        throw .communicationInterrupted
      }
      return ReadResult(
        document: capture.document, source: source, storedAccess: storedAccess,
        terminal: capture.terminal)
    }
  }
}
