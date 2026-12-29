// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension RappOperationBridge {
  /// Begin on the selected live offer, with an exact leaf match for a bound read.
  public func beginTravel(
    _ request: RappTravelRequest, operationId: RappOperationIdentifier, nowMs: UInt64
  ) throws -> RappBridgeAction {
    try beginOperation(
      .readTravel(request), operationId: operationId, localStartMs: nowMs,
      expiresAfterMs: OperationRequest.defaultLifetimeMilliseconds)
  }

  /// Send byte counts only for a live operation approved by the holder.
  public func reportTravel(
    _ value: RappTravelProgress, operationId: RappOperationIdentifier, nowMs: UInt64
  ) throws -> RappBridgeAction {
    try locked {
      var (engine, _) = try approvedTravel(operationId, nowMs: nowMs)
      guard value.follows(engine.travelProgress) else { throw RappBindingError.InvalidInput }
      engine.travelProgress = value
      side = .proxy(engine)
      return send(.travelProgress(operationId, value))
    }
  }

  /// Drain after sending card.status.
  ///
  /// A withdrawn scanner or leaf terminates the scan.
  public func takeTravelWithdrawal() -> RappBridgeAction {
    locked {
      guard !closed, case .proxy(var engine) = side, let end = engine.withdrawal else {
        return .noAction
      }
      engine.withdrawal = nil
      side = .proxy(engine)
      return action(for: end)
    }
  }

  /// The local continuous-clock deadline for releasing this approved travel read.
  public func travelConsentDeadlineMs(operationId: RappOperationIdentifier) throws -> UInt64 {
    try locked {
      guard !closed, case .proxy(let engine) = side, let live = engine.live,
        live.operationIdentifier == operationId, live.stage == .executing,
        case .readTravel = live.request.operation
      else { throw RappBindingError.WrongPhase }
      return try live.request.localDeadlineMilliseconds(
        maximumLifetimeMilliseconds: min(
          maximumLifetimeMilliseconds, OperationRequest.defaultLifetimeMilliseconds))
    }
  }

  /// Send one fragment per transport turn, checking the approval and deadline each time.
  ///
  /// Supply the result on the first turn only. A terminal step releases the card.
  public func nextTravelFrame(
    _ result: RappTravelResult?, operationId: RappOperationIdentifier, nowMs: UInt64
  ) throws -> (action: RappBridgeAction, finished: Bool) {
    try locked {
      if case .proxy(var current) = side, !closed,
        current.live?.operationIdentifier == operationId,
        let expired = try current.expireDue(
          nowMilliseconds: nowMs, maximumLifetimeMilliseconds: maximumLifetimeMilliseconds)
      {
        side = .proxy(current)
        return (action(for: expired), true)
      }
      var (engine, request) = try approvedTravel(operationId, nowMs: nowMs)
      if let result {
        guard engine.outgoing == nil, let last = engine.travelProgress,
          last.accepted == last.total, result.manifest.answers(request)
        else { throw RappBindingError.InvalidInput }
        let chunks =
          TravelChunk.messages(operationId, field: .portrait, image: result.portrait)
          + TravelChunk.messages(operationId, field: .signature, image: result.signature)
        let end = OperationResultMessage.completed(
          operationIdentifier: operationId, result: .travel(result.manifest))
        engine.outgoing = (chunks + [.operationResult(end)])[...]
      }
      guard let next = engine.outgoing?.popFirst() else { throw RappBindingError.WrongPhase }
      if case .operationResult(let end) = next {
        let completion = try engine.finishCompleted(operationIdentifier: operationId, result: end)
        side = .proxy(engine)
        return (action(for: completion), true)
      }
      side = .proxy(engine)
      return (send(next), false)
    }
  }

  private func approvedTravel(_ identifier: RappOperationIdentifier, nowMs: UInt64) throws
    -> (ProxyOperationEngine, RappTravelRequest)
  {
    guard !closed, case .proxy(let engine) = side, let live = engine.live,
      live.operationIdentifier == identifier, live.stage == .executing,
      case .readTravel(let request) = live.request.operation,
      request.unavailable(on: engine.travelStatus) == nil,
      !live.isExpired(
        nowMilliseconds: nowMs,
        maximumLifetimeMilliseconds: min(
          maximumLifetimeMilliseconds, OperationRequest.defaultLifetimeMilliseconds))
    else { throw RappBindingError.WrongPhase }
    return (engine, request)
  }
}
