// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import RappEngine

  extension RappOperationDriver {
    internal func beginTravel(_ request: RappTravelRequest) throws -> [Command] {
      try commands(
        bridge.beginTravel(
          request, operationId: entropy.operationID(), nowMs: clock.monotonicMilliseconds()))
    }

    internal func reportTravel(_ value: RappTravelProgress, operationID: RappOperationIdentifier)
      throws -> (actions: [Command], expired: Bool)
    {
      let now = clock.monotonicMilliseconds()
      let due = try bridge.expireDue(nowMs: now)
      if case .sendFrame = due { return (commands(due), true) }
      let step = try bridge.reportTravel(value, operationId: operationID, nowMs: now)
      return (commands(step), false)
    }

    internal func nextTravelFrame(_ result: RappTravelResult?, operationID: RappOperationIdentifier)
      throws -> (actions: [Command], finished: Bool)
    {
      let step = try bridge.nextTravelFrame(
        result, operationId: operationID, nowMs: clock.monotonicMilliseconds())
      return (commands(step.action), step.finished)
    }

    internal func takeTravelWithdrawal() -> (actions: [Command], ended: RappOperationIdentifier)? {
      let action = bridge.takeTravelWithdrawal()
      guard case .sendFrame(_, let identifier?) = action else { return nil }
      return (commands(action), identifier)
    }
  }

  extension RappConnectionCoordinator {
    internal func beginTravel(_ request: RappTravelRequest) async throws {
      let driver = try operationDriver()
      await handleOperation(try await driver.beginTravel(request))
    }

    /// Report a count of retained document bytes after holder approval.
    public func reportTravel(_ value: RappTravelProgress, operationID: RappOperationIdentifier)
      async throws
    {
      let driver = try operationDriver()
      let step = try await driver.reportTravel(value, operationID: operationID)
      await handleOperation(step.actions)
      if step.expired {
        answered(operationID)
        throw CancellationError()
      }
    }

    /// Send only the complete, verified disclosure on this live session.
    @preconcurrency
    public func completeTravel(
      _ result: RappTravelResult,
      operationID: RappOperationIdentifier,
      isCurrent: @MainActor @Sendable () -> Bool
    ) async throws {
      let driver = try operationDriver()
      var first: RappTravelResult? = result
      while true {
        try Task.checkCancellation()
        guard await isCurrent() else { throw CancellationError() }
        let step = try await driver.nextTravelFrame(first, operationID: operationID)
        first = nil
        await handleOperation(step.actions)
        if step.finished { break }
      }
      answered(operationID)
    }
  }
#endif
