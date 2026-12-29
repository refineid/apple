// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Buffers one operation privately.
///
/// No bytes escape until the terminal
/// manifest covers exactly the approved, complete parts.
internal struct TravelReception {
  private struct Part {
    var total: Int?
    var bytes = Data()
    var finished: Bool { total == bytes.count }
    var image: Data? { bytes.isEmpty ? nil : bytes }

    mutating func append(_ chunk: TravelChunk) throws {
      guard (total ?? chunk.total) == chunk.total, bytes.count == chunk.offset else {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
      total = chunk.total
      bytes.append(chunk.data)
    }
  }

  private enum Consent {
    case requested
    case shown
    case waiting
  }

  internal let request: RappTravelRequest
  private var consent = Consent.requested
  internal var admitted: Bool { consent != .requested }
  private var progress: RappTravelProgress?
  private var portrait = Part()
  private var signature = Part()

  private var read: Bool {
    guard let progress else { return false }
    return progress.accepted == progress.total
  }

  internal init(_ request: RappTravelRequest) {
    self.request = request
  }

  internal mutating func observe(_ event: ProgressEvent) throws {
    switch event {
    case .consentShown:
      guard consent != .shown else {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
      consent = .shown
    case .queued, .waitingForUnlock:
      guard consent != .shown else {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
      consent = .waiting
    case .waitingForCard, .cardWaitEnded:
      guard consent == .shown, progress == nil else {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
    }
  }

  internal mutating func advance(_ next: RappTravelProgress) throws {
    guard consent == .shown, next.follows(progress) else {
      throw EngineError.authenticatedProtocolViolation(.invalidResult)
    }
    progress = next
  }

  internal mutating func append(_ chunk: TravelChunk) throws {
    guard read else { throw EngineError.authenticatedProtocolViolation(.invalidResult) }
    switch chunk.field {
    case .portrait where request.fields.contains(.portrait) && signature.total == nil:
      try portrait.append(chunk)
    case .signature
    where request.fields.contains(.signature)
      && (!request.fields.contains(.portrait) || portrait.finished):
      try signature.append(chunk)
    default:
      throw EngineError.authenticatedProtocolViolation(.invalidResult)
    }
  }

  internal func finish(_ manifest: TravelManifest) throws -> RappTravelResult {
    guard read, portrait.total == manifest.portrait, signature.total == manifest.signature,
      let result = RappTravelResult(
        request: request, portrait: portrait.image, signature: signature.image,
        signatureAvailability: manifest.signatureAvailability, details: manifest.details),
      result.manifest == manifest
    else { throw EngineError.authenticatedProtocolViolation(.invalidResult) }
    return result
  }
}
