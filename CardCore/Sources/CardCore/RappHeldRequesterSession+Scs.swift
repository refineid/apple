// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappHeldRequesterSession {
    /// Armed before any frame leaves.
    ///
    /// An answer must name this exact operation
    /// on the same connection, even if the next request has the same digest.
    internal struct ScsTurn: Sendable {
      internal let identifier: RappOperationIdentifier
      internal let binding: CardBinding
      internal let qualified: Bool

      internal func matches(_ held: State) -> Bool {
        held.established && !held.finished
          && (qualified ? held.signingBinding : held.cardBinding) == binding
      }
    }

    /// Submit only the SCS action to the idle, already selected session.
    ///
    /// The returned identifier is the actual RAPP operation ID.
    ///
    /// A successful
    /// begin needs it to identify its single execute on this same session.
    public func performScs(
      _ request: ScsRemoteSignature,
      for binding: CardBinding,
      isolation _: isolated (any Actor)? = #isolation,
      isSelected: () -> Bool
    ) async throws -> (RappOperationIdentifier, Data) {
      try Task.checkCancellation()
      guard request.binding.authenticationFingerprint == binding.fingerprint,
        request.deadline > ScsRemoteSignature.now, isSelected()
      else { throw OperationError.closed }
      let turn = ScsTurn(
        identifier: try RappPlatformEntropy().operationID(), binding: binding,
        qualified: request.binding.kind == .signature)
      let (stream, continuation) = AsyncThrowingStream<RappOperationResult, any Error>.makeStream()
      let coordinator = try state.withLock { held -> RappConnectionCoordinator in
        guard turn.matches(held), !held.operating, held.pending == nil,
          !Task.isCancelled, let connection = held.coordinator
        else { throw OperationError.notEstablished }
        held.operating = true
        held.scsTurn = turn
        held.pending = continuation
        return connection
      }
      defer { releaseTurn() }
      let result = try await withTaskCancellationHandler {
        try await dispatchScs(request, turn: turn, coordinator: coordinator, replies: stream)
      } onCancel: {
        self.finish(.localRequest)
      }
      try Task.checkCancellation()
      guard state.withLock({ turn.matches($0) }), isSelected(),
        request.deadline > ScsRemoteSignature.now,
        case .signature(let raw) = result, !raw.isEmpty
      else { throw OperationError.unexpectedResult }
      return (turn.identifier, raw)
    }

    private func dispatchScs(
      _ request: ScsRemoteSignature,
      turn: ScsTurn,
      coordinator: RappConnectionCoordinator,
      replies: AsyncThrowingStream<RappOperationResult, any Error>
    ) async throws -> RappOperationResult {
      let now = ScsRemoteSignature.now
      guard request.deadline > now else {
        Self.settle(
          state, .failure(OperationError.closed), identifier: turn.identifier, from: coordinator)
        throw OperationError.closed
      }
      let deadline = now + min(request.deadline - now, policy.maximumOperationLifetimeMilliseconds)
      let timeout = Task {
        let started = ScsRemoteSignature.now
        if deadline > started { try? await Task.sleep(for: .milliseconds(deadline - started)) }
        if !Task.isCancelled { finish(.localRequest, ifPending: turn.identifier) }
      }
      defer { timeout.cancel() }
      do {
        try await coordinator.dispatchScs(request, identifier: turn.identifier, deadline: deadline)
      } catch {
        Self.settle(state, .failure(error), identifier: turn.identifier, from: coordinator)
      }
      var iterator = replies.makeAsyncIterator()
      guard let result = try await iterator.next(), deadline > ScsRemoteSignature.now else {
        throw OperationError.closed
      }
      return result
    }
  }

  extension RappConnectionCoordinator {
    fileprivate func dispatchScs(
      _ request: ScsRemoteSignature, identifier: RappOperationIdentifier, deadline: UInt64
    ) async throws {
      try Task.checkCancellation()
      let driver = try operationDriver()
      let now = ScsRemoteSignature.now
      guard deadline > now else { throw RappHeldRequesterSession.OperationError.closed }
      let wire = RappScsRequest(
        binding: request.binding, keyProfile: request.keyProfile.binding,
        algorithm: request.algorithm.binding, digest: request.digest)
      let commands = try await driver.beginScsSign(
        identifier: identifier, request: wire, expiresAfterMilliseconds: deadline - now)
      try Task.checkCancellation()
      await handleOperation(commands)
    }
  }
#endif
