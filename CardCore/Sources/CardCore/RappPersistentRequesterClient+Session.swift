// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import OSLog
  import RappEngine

  /// The authenticated exchange the requester runs once its transport has
  /// reached the holder.
  extension RappPersistentRequesterClient {
    #if DEBUG
      private static let logger = Logger(subsystem: "fi.refineid.ReFineID", category: "rapp-client")
    #endif
    internal func establish() async {
      do {
        guard let pair = try await resolvedPair() else {
          finish(error: .noSelectedPair)
          return
        }
        let pairID = pair.metadata().pairId
        let coordinator = try RappConnectionCoordinator(
          role: .requester,
          pair: pair,
          displayName: RappLocalName.displayName,
          transport: transport,
          maximumLifetimeMilliseconds: policy.maximumOperationLifetimeMilliseconds
        )
        let installed = state.withLock { state -> Bool in
          guard state.coordinator == nil, !state.completed else { return false }
          state.coordinator = coordinator
          state.pairID = pairID
          return true
        }
        guard installed else { return }

        Task { [weak self] in
          for await event in coordinator.events {
            await self?.receive(event, from: coordinator)
          }
        }
        await coordinator.start()
      } catch {
        finish(error: .protocolFailure)
      }
    }

    private func receive(
      _ event: RappConnectionCoordinator.Event,
      from coordinator: RappConnectionCoordinator
    ) async {
      switch event {
      case .established:
        state.withLock { $0.established = true }
        if case .webEidAuthentication = operation { return }
        await beginOperation(on: coordinator)

      case .progress(_, let progressEvent):
        RappRequesterNotices.post(progress: progressEvent)

      case .peerNamed(let name):
        recordPeer(name)

      case .completed(_, let result):
        await handleCompleted(result, on: coordinator)

      case .terminal(_, let reason):
        await handleTerminal(reason, on: coordinator)

      case .closed(let reason):
        handleClosed(reason)

      case .cardStatus(let status):
        await confirmWebCard(status, on: coordinator)

      case .operationEnded, .answered:
        // A one-shot request offers nothing to a local consumer; the
        // registry's held session acts on the custodian's word. An
        // operation that ends with the session is reported by the close,
        // and only a custodian answers an operation.
        break

      case .inspectPrerequisites, .awaitUserApproval, .executeSafeRead,
        .executeCardCommand:
        #if DEBUG
          Self.logger.notice(
            "[RappRequester] coordinator unexpected proxy event on requester"
          )
        #endif
        await coordinator.close()
        finish(error: .protocolFailure)
      }
    }

    private func recordPeer(_ name: RappDisplayName) {
      if let pairID = state.withLock({ $0.pairID }) {
        RappPeerName.record(name, pairID: pairID, in: vault)
      }
    }

    private func confirmWebCard(_ status: RappCardStatus, on coordinator: RappConnectionCoordinator)
      async
    {
      guard case .webEidAuthentication(let binding, _, _, _) = operation else { return }
      guard status.card == .present(binding.certificate), webLoginIsCurrent() else {
        finish(error: .protocolFailure)
        await coordinator.close()
        return
      }
      await beginOperation(on: coordinator)
    }

    private func handleCompleted(
      _ result: RappOperationResult,
      on coordinator: RappConnectionCoordinator
    ) async {
      RappRequesterNotices.post(RappRequesterNotices.cardWaitEnded)
      let response = operation?.response(for: result)
      await coordinator.close()
      if let response {
        finish(response: response)
      } else {
        #if DEBUG
          Self.logger.notice("[RappRequester] completed with unexpected result")
        #endif
        finish(error: .unexpectedResult)
      }
    }

    private func handleTerminal(
      _ reason: RappTerminalReason,
      on coordinator: RappConnectionCoordinator
    ) async {
      RappRequesterNotices.post(RappRequesterNotices.cardWaitEnded)
      #if DEBUG
        Self.logger.notice(
          "[RappRequester] coordinator terminal reason: \(String(describing: reason), privacy: .public)"
        )
      #endif
      await coordinator.close()
      finish(error: .terminal(reason))
    }

    private func handleClosed(_ reason: RappConnectionCoordinator.CloseReason) {
      RappRequesterNotices.post(RappRequesterNotices.cardWaitEnded)
      if reason.serviceWithdrawn {
        RappRequesterNotices.post(RappRequesterNotices.serviceWithdrawn)
      }
      endPairing(after: reason)
      #if DEBUG
        Self.logger.notice(
          "[RappRequester] coordinator closed: \(String(describing: reason), privacy: .public)"
        )
      #endif
      finish(error: .transport)
    }

    /// Ends the pairing this request ran over when the custodian revoked it.
    private func endPairing(after reason: RappConnectionCoordinator.CloseReason) {
      guard reason.peerRevokedPairing,
        let pairID = state.withLock({ $0.pairID })
      else { return }
      try? RappPairRevocation.revoke(pairID: pairID, in: vault, clock: RappPlatformClock())
      RappRequesterNotices.post(RappRequesterNotices.pairingRevoked)
    }

    /// Asks for the operation this request was made for, once.
    private func beginOperation(on coordinator: RappConnectionCoordinator) async {
      let shouldStart = state.withLock { state -> Bool in
        guard !state.operationStarted, !state.completed else { return false }
        state.operationStarted = true
        return true
      }
      guard shouldStart, let operation else { return }
      guard webLoginIsCurrent(), let lifetime = remainingLifetime() else {
        finish(error: .timedOut)
        await coordinator.close()
        return
      }
      do {
        try await coordinator.begin(operation, lifetime: lifetime)
      } catch let localError as RappOperationDriver.LocalError where localError == .wrongPhase {
        #if DEBUG
          Self.logger.notice(
            "[RappRequester] beginOperation failed with wrongPhase: \(String(describing: localError), privacy: .public)"
          )
        #endif
        await coordinator.close()
        finish(error: .transport)
      } catch {
        #if DEBUG
          Self.logger.notice(
            "[RappRequester] beginOperation failed: \(String(describing: error), privacy: .public)"
          )
        #endif
        await coordinator.close()
        finish(error: .protocolFailure)
      }
    }
  }
#endif
