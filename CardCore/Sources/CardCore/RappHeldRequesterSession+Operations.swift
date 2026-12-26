// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import os
  import RappEngine

  extension RappHeldRequesterSession {
    /// Runs one operation over the session and answers what it yields.
    ///
    /// The session carries one operation at a time (RAPP v26.12.25 §8.1
    /// item 1): one that arrives while another runs waits for it, first come
    /// first served, instead of being refused. The session must be
    /// established.
    public func perform(_ operation: RappRequesterOperation) async throws
      -> RappRequesterResponse
    {
      await takeTurn()
      defer { releaseTurn() }
      try Task.checkCancellation()
      return try await performOnTurn(
        operation, lifetime: policy.maximumOperationLifetimeMilliseconds, binding: nil)
    }

    /// Run only the operation that holds the session turn.
    internal func performOnTurn(
      _ operation: RappRequesterOperation, lifetime: UInt64, binding: CardBinding?
    ) async throws -> RappRequesterResponse {
      let shared = state
      let result = try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<RappOperationResult, any Error>) in
        let armed: Result<RappConnectionCoordinator, OperationError> = shared.withLock { held in
          guard !held.finished, !Task.isCancelled,
            binding == nil || held.cardBinding == binding
          else { return .failure(.closed) }
          guard held.established, let coordinator = held.coordinator else {
            return .failure(.notEstablished)
          }
          held.pending = continuation
          return .success(coordinator)
        }
        switch armed {
        case .failure(let refusal):
          continuation.resume(throwing: refusal)

        case .success(let coordinator):
          Task {
            do {
              if let binding, !shared.withLock({ $0.cardBinding == binding && !$0.finished }) {
                throw OperationError.closed
              }
              try await coordinator.begin(operation, lifetime: lifetime)
            } catch {
              Self.settle(shared, .failure(OperationError.unexpectedResult))
            }
          }
        }
      }
      guard let response = operation.response(for: result) else {
        throw OperationError.unexpectedResult
      }
      return response
    }

    /// Waits until no other operation runs over the session, and returns at
    /// once when the session has ended, so the caller finds it closed.
    private func takeTurn() async {
      let shared = state
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let proceeds = shared.withLock { held -> Bool in
          if held.finished { return true }
          if !held.operating {
            held.operating = true
            return true
          }
          held.waitingForTurn.append(continuation)
          return false
        }
        if proceeds { continuation.resume() }
      }
    }

    /// Hands the turn to the operation that waited longest.
    internal func releaseTurn() {
      let next = state.withLock { held -> CheckedContinuation<Void, Never>? in
        guard !held.waitingForTurn.isEmpty else {
          held.operating = false
          return nil
        }
        return held.waitingForTurn.removeFirst()
      }
      next?.resume()
    }
  }
#endif
