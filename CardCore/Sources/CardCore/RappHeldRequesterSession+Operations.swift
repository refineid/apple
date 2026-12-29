// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import os
  import RappEngine

  extension RappHeldRequesterSession {
    /// Runs one operation over the session and answers what it yields.
    ///
    /// The session carries one operation at a time (RAPP v26.12.29 §8.1
    /// item 1): one that arrives while another runs waits for it, first come
    /// first served, instead of being refused. The session must be
    /// established.
    @preconcurrency
    public func perform(
      _ operation: RappRequesterOperation
    ) async throws
      -> RappRequesterResponse
    {
      let binding = operation.requiresSigningAvailability ? signingBinding : nil
      guard !operation.requiresSigningAvailability || binding != nil else {
        throw OperationError.closed
      }
      try await takeTurn(until: .distantFuture)
      defer { releaseTurn() }
      try Task.checkCancellation()
      let response = try await withTaskCancellationHandler {
        try await performOnTurn(
          operation, lifetime: policy.maximumOperationLifetimeMilliseconds, binding: binding,
          isolation: #isolation
        ) { true }
      } onCancel: {
        self.finish(.localRequest)
      }
      guard binding == nil || signingBinding == binding else { throw OperationError.closed }
      return response
    }

    /// Select and arm in one turn on the caller's actor.
    ///
    /// Buffer a fast reply until
    /// begin returns, so dispatch stays in the caller's cancellable task.
    internal func performOnTurn(
      _ operation: RappRequesterOperation,
      lifetime: UInt64,
      binding: CardBinding?,
      isolation _: isolated (any Actor)?,
      isSelected: () -> Bool
    ) async throws -> RappRequesterResponse {
      let (stream, continuation) = AsyncThrowingStream<RappOperationResult, any Error>.makeStream()
      try Task.checkCancellation()
      guard isSelected() else { throw OperationError.closed }
      let coordinator = try state.withLock { held -> RappConnectionCoordinator in
        guard !held.finished, !Task.isCancelled,
          !operation.requiresSigningAvailability || binding != nil,
          binding == nil || held.binding(for: operation) == binding
        else { throw OperationError.closed }
        guard held.established, let coordinator = held.coordinator else {
          throw OperationError.notEstablished
        }
        held.pending = continuation
        return coordinator
      }
      do {
        try await coordinator.begin(operation, lifetime: lifetime)
      } catch {
        Self.settle(state, .failure(OperationError.unexpectedResult))
      }
      var iterator = stream.makeAsyncIterator()
      guard let result = try await iterator.next() else { throw OperationError.closed }
      guard let response = operation.response(for: result) else {
        throw OperationError.unexpectedResult
      }
      return response
    }

    /// A turn belongs either to the next waiter or to its cancellation.
    ///
    /// Only the one that removes the waiter can resume it.
    private func abandon(_ waiterID: UUID, error: any Error) {
      let waiter = state.withLock { held -> Waiter? in
        guard let index = held.waitingForTurn.firstIndex(where: { $0.waiterID == waiterID })
        else { return nil }
        return held.waitingForTurn.remove(at: index)
      }
      waiter?.turn.resume(throwing: error)
    }

    internal func takeTurn(until deadline: Date) async throws {
      let waiterID = UUID()
      let timeout = Task {
        guard deadline != .distantFuture else { return }
        try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
        abandon(waiterID, error: OperationError.terminal(.operationExpired))
      }
      defer { timeout.cancel() }
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, any Error>) in
          let proceeds = state.withLock { held -> Bool in
            if held.finished { return true }
            if !held.operating {
              held.operating = true
              return true
            }
            held.waitingForTurn.append(Waiter(waiterID: waiterID, turn: turn))
            return false
          }
          if proceeds {
            turn.resume()
          } else if Task.isCancelled {
            abandon(waiterID, error: CancellationError())
          } else if Date() >= deadline {
            abandon(waiterID, error: OperationError.terminal(.operationExpired))
          }
        }
      } onCancel: {
        self.abandon(waiterID, error: CancellationError())
      }
    }

    /// Hands the turn to the operation that waited longest.
    internal func releaseTurn() {
      let next = state.withLock { held -> Waiter? in
        guard !held.waitingForTurn.isEmpty else {
          held.operating = false
          return nil
        }
        return held.waitingForTurn.removeFirst()
      }
      next?.turn.resume()
    }
  }
#endif
