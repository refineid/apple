// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import RappEngine

  extension RappPhoneProxyDispatcher {
    /// Prompting ends the current NFC field.
    ///
    /// A Web eID preflight cannot move to another channel (§9.2).
    internal static func preflightRetryRefusal(
      kind: RappOperationDriver.OperationKind, usesReader: Bool, now: UInt64, deadline: UInt64
    ) -> RappCardExecutor.Refusal? {
      if now > deadline { return .expiredBeforeCredential }
      if kind == .webEidAuthenticate, !usesReader { return .cardUnavailable }
      return nil
    }

    /// Resolve a lease again at dispatch, before any work can reach the card.
    internal func authenticate(
      _ identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      accessNumber: String?,
      coordinator: RappConnectionCoordinator
    ) async -> RappCardExecutor.Outcome? {
      guard let pin = pin1ByOperation.removeValue(forKey: identifier),
        let key = operation.keyProfile, let algorithm = operation.algorithm,
        let token = credentialCancellations[identifier], !token.isCancelled,
        let deadline = try? await coordinator.loginDeadline(operationID: identifier)
      else { return nil }
      let epoch: UInt64
      if case .heldPin1(let lease) = pin {
        epoch = lease.epoch
      } else {
        epoch = HeldPin1.shared.epoch
      }
      let approval = HeldPin1.Login(
        pairID: pairID, route: RappCardRoute.current, epoch: epoch, deadline: deadline)
      let parameters = RappCardExecutor.SignParameters(
        cardAccessNumber: accessNumber, pin: pin, keyProfile: key, algorithm: algorithm,
        digest: operation.digest, expectedLeaf: operation.certificate,
        cancellation: token, login: registrations[identifier], approval: approval)
      return await driveLogin(
        identifier, operation: operation, parameters: parameters, coordinator: coordinator)
    }

    /// The only resumable outcome proves the credential command never started.
    private func driveLogin(
      _ identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      parameters: RappCardExecutor.SignParameters,
      coordinator: RappConnectionCoordinator
    ) async -> RappCardExecutor.Outcome? {
      guard let action = action(for: operation) else { return nil }
      var request = parameters
      while let approval = request.approval {
        let unlocked = await unlockForLogin(
          identifier, action: action, coordinator: coordinator, deadline: approval.deadline)
        guard RappPlatformClock().monotonicMilliseconds() <= approval.deadline else {
          return .refusedBeforeCredentialTransmit(.expiredBeforeCredential)
        }
        guard unlocked, !sessionEnded, !Task.isCancelled,
          request.cancellation?.isCancelled == false, request.permitsLogin,
          await approval.route.isCurrent
        else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
        if operation.kind == .webEidAuthenticate {
          guard let expected = operation.certificate,
            approval.route.usesReader
              || (request.login?.fingerprint == expected && request.login?.isCurrent == true)
          else { return nil }
        }
        if case .heldPin1(let lease) = request.pin {
          guard await loginScope(for: operation) == lease.scope, request.permitsLogin
          else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
        }
        guard !sessionEnded, request.cancellation?.isCancelled == false, !Task.isCancelled
        else { return nil }
        let outcome = await RappCardExecutor.browserAuthentication(request)
        if outcome.outcome == .refusedBeforeCredentialTransmit(.lockedBeforeCredential) {
          request.approval?.resuming = true
          continue
        }
        return await settleLogin(
          outcome, identifier: identifier, operation: operation, parameters: request)
      }
      return nil
    }

    private func settleLogin(
      _ outcome: RappCardExecutor.BrowserAuthenticationOutcome,
      identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      parameters: RappCardExecutor.SignParameters
    ) async -> RappCardExecutor.Outcome? {
      guard let approval = parameters.approval, let token = parameters.cancellation else {
        return nil
      }
      let scope = await loginScope(for: operation)
      guard !sessionEnded, !token.isCancelled, !Task.isCancelled,
        credentialCancellations[identifier] === token, parameters.login?.isCurrent != false,
        HeldPin1.shared.accepts(pairID: pairID)
      else {
        HeldPin1.shared.cancel(pairID: pairID, startingEpoch: approval.epoch)
        return nil
      }
      if scope == nil, !outcome.outcome.isResult {
        HeldPin1.shared.cancel(pairID: pairID, startingEpoch: approval.epoch)
      }
      // An entered PIN may finish as the system closes its NFC sheet. A
      // held PIN must remain bound to the same live card through settlement.
      let authorized = HeldPin1.shared.settle(
        outcome.pin1Settlement(spending: parameters.pin, for: operation.kind),
        for: scope, startingEpoch: approval.epoch)
      if case .heldPin1(let lease) = parameters.pin, outcome.outcome.isResult {
        guard authorized else { return .completionAmbiguous }
        signedWithHold[identifier] = lease
      }
      guard HeldPin1.shared.accepts(pairID: pairID) else { return nil }
      return outcome.outcome
    }

    /// Bound a second unlock wait by the original login deadline.
    private func unlockForLogin(
      _ identifier: RappOperationIdentifier,
      action: RappAuthorizationRequest.Action,
      coordinator: RappConnectionCoordinator,
      deadline: UInt64
    ) async -> Bool {
      guard RappPlatformClock().monotonicMilliseconds() <= deadline else { return false }
      let timeout = loginTimeout(identifier, deadline: deadline, prompt: nil)
      defer { timeout.cancel() }
      return await awaitUnlock(operationID: identifier, action: action, coordinator: coordinator)
    }

    /// The bridge has approved this login, but no credential command has started.
    internal func loginTimeout(
      _ identifier: RappOperationIdentifier, deadline: UInt64, prompt: String?
    ) -> Task<Void, Never> {
      Task {
        let now = RappPlatformClock().monotonicMilliseconds()
        if now <= deadline {
          let delay = Int64(clamping: deadline - now)
          try? await Task.sleep(for: .milliseconds(delay) + .milliseconds(1))
        }
        guard !Task.isCancelled else { return }
        await endUnlockWait(identifier)
        if let prompt { await inbox.cancel(prompt) }
      }
    }
  }
#endif
