// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The requester's operations on one session: one live at a time, every
/// identifier used once.
///
/// Nothing outlives the session. A missing signature result is uncertain
/// and must never trigger an automatic retry (RAPP section 9.5).
internal struct RequesterOperationEngine {
  /// Until the first progress event, another report can cross our outbound request.
  private struct Withdrawal {
    let admitted: Bool
    let error: ResultError
  }

  private var live: OperationRequest?
  private var scan: TravelReception?
  private var status: RappCardStatus?
  private var withdrawal: Withdrawal?
  private var used: Set<RappOperationIdentifier> = []

  internal init() {
    self.live = nil
  }

  /// Travel disclosures and SCS signatures cannot be released after their deadlines.
  internal func releaseExpired(now: UInt64, maximum: UInt64) -> Bool {
    guard let live else { return false }
    let limit: UInt64
    switch live.operation {
    case .readTravel:
      limit = min(maximum, OperationRequest.defaultLifetimeMilliseconds)
    case .scsSign:
      limit = maximum
    default:
      return false
    }
    let deadline = try? live.localDeadlineMilliseconds(maximumLifetimeMilliseconds: limit)
    return deadline.map { now > $0 } ?? true
  }

  /// Starts an operation; the returned message is its `operation.request`.
  internal mutating func begin(_ request: OperationRequest) throws -> TypedMessage {
    guard live == nil else { throw EngineError.liveOperation }
    guard !used.contains(request.operationIdentifier) else {
      throw EngineError.duplicateLocalOperationIdentifier
    }
    do {
      try request.validate()
    } catch {
      throw EngineError.invalidLocalValue
    }
    if case .readTravel(let travel) = request.operation {
      guard travel.unavailable(on: status) == nil else { throw EngineError.invalidLocalValue }
      scan = TravelReception(travel)
    }
    used.insert(request.operationIdentifier)
    live = request
    return .operationRequest(request)
  }

  /// Classifies one authenticated inbound message.
  ///
  /// - Throws: ``EngineError/authenticatedProtocolViolation(_:)`` when the
  ///   custodian sends a message only a requester sends, or a result that
  ///   does not answer the live request; the session closes.
  internal mutating func receive(_ message: TypedMessage) throws -> RequesterDispatch {
    try checkWithdrawal(message)
    switch message {
    case .cardStatus(let status):
      return try receiveStatus(status)

    case .travelChunk(let chunk):
      return try receiveChunk(chunk)

    case .travelProgress(let identifier, let value):
      guard scan != nil, live?.operationIdentifier == identifier else {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
      try scan?.advance(value)
      return .travelProgress(identifier, value)

    case .error(let error):
      return receiveError(error)

    case .operationProgress(let progress):
      guard live?.operationIdentifier == progress.operationIdentifier else {
        return .ignored(operationIdentifier: progress.operationIdentifier)
      }
      try scan?.observe(progress.event)
      return .progress(operationIdentifier: progress.operationIdentifier, event: progress.event)

    case .operationResult(let result):
      return try receiveResult(result)

    case .operationRequest, .operationRequestRefused:
      throw EngineError.authenticatedProtocolViolation(.requesterOnlyMessage)

    case .other:
      return .notOperation(message)
    }
  }

  private mutating func checkWithdrawal(_ message: TypedMessage) throws {
    guard let withdrawal else { return }
    if case .cardStatus = message, !withdrawal.admitted { return }
    guard case .operationResult(let result) = message,
      live?.operationIdentifier == result.operationIdentifier,
      result.status == .rejected, result.error == withdrawal.error
    else { throw EngineError.authenticatedProtocolViolation(.invalidResult) }
    self.withdrawal = nil
  }

  private mutating func receiveChunk(_ chunk: TravelChunk) throws -> RequesterDispatch {
    guard scan != nil, live?.operationIdentifier == chunk.identifier else {
      throw EngineError.authenticatedProtocolViolation(.invalidResult)
    }
    try scan?.append(chunk)
    return .ignored(operationIdentifier: chunk.identifier)

  }

  private mutating func receiveStatus(_ status: RappCardStatus) throws -> RequesterDispatch {
    if withdrawal != nil {
      guard case .readTravel(let request) = live?.operation else {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
      guard let failure = request.unavailable(on: status) else { return .travelInterrupted }
      withdrawal = Withdrawal(admitted: false, error: failure.error)
    } else if let scan, let failure = scan.request.unavailable(on: status) {
      withdrawal = Withdrawal(admitted: scan.admitted, error: failure.error)
      self.scan = nil
    }
    self.status = status
    return .cardStatus(status)
  }

  /// The session closed: the live operation, if any, is lost with it.
  internal mutating func sessionClosed() -> RappOperationIdentifier? {
    withdrawal = nil
    used = []
    scan = nil
    status = nil
    defer { live = nil }
    return live?.operationIdentifier
  }

  private mutating func receiveResult(_ result: OperationResultMessage) throws
    -> RequesterDispatch
  {
    let operationIdentifier = result.operationIdentifier
    guard let request = live, request.operationIdentifier == operationIdentifier else {
      return .ignored(operationIdentifier: operationIdentifier)
    }
    live = nil
    defer { scan = nil }
    do {
      try result.validate(for: operationIdentifier, operation: request.operation)
    } catch {
      throw EngineError.authenticatedProtocolViolation(.invalidResult)
    }
    if result.status == .completed {
      do {
        let output = try result.typedResult(for: request.operation)
        if case .travel(let manifest) = output {
          guard let scan else { throw EngineError.authenticatedProtocolViolation(.invalidResult) }
          return .travelCompleted(operationIdentifier, try scan.finish(manifest))
        }
        return .completed(operationIdentifier: operationIdentifier, result: output)
      } catch {
        throw EngineError.authenticatedProtocolViolation(.invalidResult)
      }
    }
    guard let error = result.error else {
      throw EngineError.authenticatedProtocolViolation(.invalidResult)
    }
    return .ended(operationIdentifier: operationIdentifier, status: result.status, error: error)
  }

  private mutating func receiveError(_ error: ProtocolErrorMessage) -> RequesterDispatch {
    guard let operationIdentifier = error.operationIdentifier else {
      return .peerError(error.error)
    }
    guard live?.operationIdentifier == operationIdentifier else {
      return .ignored(operationIdentifier: operationIdentifier)
    }
    live = nil
    scan = nil
    return .refused(operationIdentifier: operationIdentifier, error: error.error)
  }
}
