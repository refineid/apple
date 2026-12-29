// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import os

extension TravelDocumentReader {
  private struct ReadChannel: CardChannel {
    let source: any CardChannel
    let cancelled: OSAllocatedUnfairLock<Bool>

    var readChunkLength: ReadChunkLength { source.readChunkLength }

    func transmit(_ payload: Data) throws -> Data {
      guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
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

    /// Check again inside the session, after any reader reset and before
    /// the first card operation.
    ///
    /// Stored access cannot fall back to manual.
    internal func checkAccess(answerToReset bytes: Data?) throws(ReadError) {
      if let storedAccess {
        guard storedAccess.matches(answerToReset: bytes) else { throw .noCardPresent }
      } else if let bytes, FineidCardModel.travelAccess(answerToReset: bytes) == .blocked {
        throw .notTravelDocument
      }
    }

    internal func read(
      _ source: any CardChannel, answerToReset: Data?, message: ((String) -> Void)?
    ) throws -> Capture {
      try checkAccess(answerToReset: answerToReset)
      guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
      let channel = ReadChannel(source: source, cancelled: cancelled)
      try? CardOperations(channel: channel).selectMainFile()
      let secure = try CardOperations.openTravelDocumentChannel(
        over: channel, password: PacePassword(cardAccessNumber: access))
      guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
      var lastPercentage: Int?
      var finalProgress: TravelDocumentProgress?
      let document = try CardOperations.readTravelDocument(
        over: secure, selection: selection, expectedSecurityObject: expectedSecurityObject,
        expectedCertificate: expectedCertificate
      ) { event in
        guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
        guard event.percentage != lastPercentage else { return }
        lastPercentage = event.percentage
        if event.accepted == event.total {
          finalProgress = event
        } else {
          message?(NearFieldMeter.travel(NearFieldMeter.detected, received: event.percentage))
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
      if case .readerSlot(_, let identifier) = source, binding != identifier {
        throw .noCardPresent
      }
      guard !Task.isCancelled, !cancelled.withLock({ $0 }) else {
        throw .communicationInterrupted
      }
      progress(capture.terminal)
      guard !Task.isCancelled, !cancelled.withLock({ $0 }) else {
        throw .communicationInterrupted
      }
      return ReadResult(document: capture.document, source: source)
    }
  }
}
