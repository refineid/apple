// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine

  /// Completion, failure, and cancellation handling for one authenticated
  /// phone-side RAPP connection.
  extension RappPhoneProxyDispatcher {
    /// What follows an outcome that may be a refused PIN.
    internal enum RefusedPinStep {
      /// The holder entered a new PIN for the same operation.
      case askedAgain
      /// The holder declined; the operation has ended.
      case declined
      /// The outcome ends the operation as it stands.
      case outcomeStands
    }

    /// Why the holder is asked for the PIN again for the same operation.
    internal enum PinRequest {
      /// A held PIN 1 could not be spent; the prompt is a first one.
      case afresh
      /// The card refused the PIN entered; the prompt says so.
      case afterRefusal(String)

      /// What the prompt tells the holder beyond the operation.
      internal var notice: String? {
        switch self {
        case .afresh:
          nil

        case .afterRefusal(let notice):
          notice
        }
      }
    }

    internal func finishRead(
      _ outcome: RappNfcCardExecutor.Outcome,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      if case .result(let bytes) = outcome {
        try? await coordinator.completeCertificate(operationID: operationID, der: bytes)
      } else {
        await finishFailure(outcome, operationID: operationID, coordinator: coordinator)
      }
    }

    /// A completed card operation can outlive the selection or the prompt.
    private func mayAnswerLogin(
      _ operationID: RappOperationIdentifier, operation: RappOperationDriver.Operation
    ) async -> Bool {
      guard let token = credentialCancellations[operationID], !token.isCancelled else {
        return false
      }
      let login = registrations[operationID]
      let current = await MainActor.run {
        let route = RappCardRoute.current
        if operation.kind == .browserAuthenticate { return route.isCurrent }
        guard let expected = operation.certificate,
          PhonePersistentTokenRelay.shared.servedCardFingerprint == expected
        else { return false }
        if !route.usesReader {
          guard let login, login.fingerprint == expected, login.isCurrent else { return false }
        }
        return route.isCurrent
      }
      guard current, !sessionEnded, !Task.isCancelled,
        credentialCancellations[operationID] === token, !token.isCancelled
      else { return false }
      if let lease = signedWithHold.removeValue(forKey: operationID) {
        return lease.scope.pairID == pairID && HeldPin1.shared.entry(for: lease) != nil
      }
      return HeldPin1.shared.accepts(pairID: pairID)
    }

    internal func finishSignature(
      _ outcome: RappNfcCardExecutor.Outcome,
      operationID: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      coordinator: RappConnectionCoordinator
    ) async {
      if case .result(let signature) = outcome {
        if operation.kind == .webEidAuthenticate || operation.kind == .browserAuthenticate {
          guard await mayAnswerLogin(operationID, operation: operation) else {
            try? await coordinator.cardError(operationID: operationID)
            return
          }
        }
        do {
          #if DEBUG
            HolderTrace.say(session: traceOrdinal, "answering with \(signature.count) bytes")
          #endif
          try await coordinator.completeSignature(
            operationID: operationID,
            signature: signature
          )
          OperationPhaseTrace.mark("result-sent")
          #if DEBUG
            HolderTrace.say(session: traceOrdinal, "answer accepted")
          #endif
        } catch {
          #if DEBUG
            HolderTrace.say(
              session: traceOrdinal, "answer refused: \(String(describing: error))")
            DevErrorLog.report(
              "signature not delivered: \(DevErrorLog.reason(error))", source: .app)
          #endif
        }
      } else {
        await finishFailure(outcome, operationID: operationID, coordinator: coordinator)
      }
    }

    /// Asks the holder for the PIN again when the card refused the one
    /// entered and the retry floor still allows a verification (RAPP
    /// v26.12.29 §10.2), telling the holder the attempts left; or, when a
    /// held PIN 1 could not be spent, asks as on a first prompt.
    internal func askAgainAfterRefusedPin(
      _ outcome: RappNfcCardExecutor.Outcome,
      operationID: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      coordinator: RappConnectionCoordinator
    ) async -> RefusedPinStep {
      guard let request = pinRequest(after: outcome), let action = action(for: operation)
      else { return .outcomeStands }
      var deadline: UInt64?
      if case .rejected(let rejection) = outcome {
        applyRejectedCredential(rejection)
      } else if operation.kind == .browserAuthenticate || operation.kind == .webEidAuthenticate {
        guard let limit = try? await coordinator.loginDeadline(operationID: operationID)
        else { return .declined }
        if let refusal = Self.preflightRetryRefusal(
          kind: operation.kind, usesReader: RappCardRoute.current.usesReader,
          now: RappPlatformClock().monotonicMilliseconds(), deadline: limit)
        {
          await finishRefusal(refusal, operationID: operationID, coordinator: coordinator)
          return .declined
        }
        deadline = limit
      }
      let timeout = deadline.map { limit in
        loginTimeout(operationID, deadline: limit, prompt: requestID(for: operationID))
      }
      defer { timeout?.cancel() }
      pin1ByOperation.removeValue(forKey: operationID)
      pin2ByOperation.removeValue(forKey: operationID)
      let decision = await ask(
        operationID: operationID, operation: operation, action: action,
        retry: (request.notice, deadline), coordinator: coordinator)
      let current = await RappCardRoute.current.isCurrent
      if let deadline, RappPlatformClock().monotonicMilliseconds() > deadline {
        try? await coordinator.expireUnstartedLogin(operationID: operationID)
        return .declined
      }
      guard current else {
        try? await coordinator.cardError(operationID: operationID)
        return .declined
      }
      guard acceptDecision(decision, operationID: operationID, operation: operation) else {
        try? await coordinator.deny(operationID: operationID)
        return .declined
      }
      return .askedAgain
    }

    /// Why the holder is asked for the PIN again, or nil when the outcome
    /// ends the operation as it stands.
    internal func pinRequest(after outcome: RappNfcCardExecutor.Outcome) -> PinRequest? {
      switch outcome {
      case .rejected(.credential(let role, let remaining?))
      where role != .puk && remaining.attemptsRemaining >= RetryFloor.minimumAttemptsToProceed:
        .afterRefusal(
          CredentialOutcomeMessage.rejection(
            PresentedCredential(role), remaining: remaining))

      case .refusedBeforeCredentialTransmit(.invalidCredential(let role)) where role != .puk:
        .afterRefusal(
          CredentialOutcomeMessage.incorrect(PresentedCredential(role)))

      case .refusedBeforeCredentialTransmit(.heldPin1Unconfirmed):
        .afresh

      default:
        nil
      }
    }

    private func withdrawSigning() async {
      guard let selectedSigningOffer else { return }
      self.selectedSigningOffer = nil
      await MainActor.run { PhonePersistentTokenRelay.shared.withdrawSigning(selectedSigningOffer) }
    }

    /// Ends the operation with the result its outcome names (§10.3).
    internal func finishFailure(
      _ outcome: RappNfcCardExecutor.Outcome,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      #if DEBUG
        HolderTrace.say(session: traceOrdinal, "finishFailure: outcome=\(outcome)")
        Self.reportFailure(outcome)
      #endif
      switch outcome {
      case .result:
        await coordinator.close()

      case .rejected(.cardAccessNumber):
        CardCredentialStore.forgetEveryCardAccessNumber()
        try? await coordinator.operationFailed(operationID: operationID)

      case .rejected(.credential(let role, let remaining)):
        // The card refused the PIN and the floor allows no further
        // verification: the remaining attempts are the issuer's. An answer
        // with no tries left, or with no count, is the card's "blocked".
        if role == .pin2 { await withdrawSigning() }
        applyRejectedCredential(.credential(role, remaining: remaining))
        if let remaining, !remaining.isBlocked {
          await refuseAtRetryFloor(
            role: role,
            verdict: RetryFloor.evaluate(freshReading: remaining),
            remaining: remaining)
        } else {
          await inbox.inform(CredentialOutcomeMessage.blocked(role))
        }
        try? await coordinator.retryFloor(operationID: operationID)

      case .refusedBeforeCredentialTransmit(let refusal):
        await finishRefusal(refusal, operationID: operationID, coordinator: coordinator)

      case .completionAmbiguous:
        try? await coordinator.cardError(operationID: operationID)
      }
    }

    private func finishRefusal(
      _ refusal: RappCardExecutor.Refusal,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      switch refusal {
      case .cardUnavailable, .lockedBeforeCredential:
        try? await coordinator.cardError(operationID: operationID)

      case .expiredBeforeCredential:
        try? await coordinator.expireUnstartedLogin(operationID: operationID)

      case .credentialBlocked(let role):
        if role == .pin2 { await withdrawSigning() }
        await inbox.inform(CredentialOutcomeMessage.blocked(role))
        try? await coordinator.retryFloor(operationID: operationID)

      case .credentialInvalidated(let role):
        if role == .pin2 { await withdrawSigning() }
        await refuseAtRetryFloor(role: role, verdict: .refuseUnreadable, remaining: nil)
        try? await coordinator.retryFloor(operationID: operationID)

      case .retryFloor(let role, let verdict):
        if role == .pin2, verdict == .refuseLowAttempts { await withdrawSigning() }
        await refuseAtRetryFloor(role: role, verdict: verdict, remaining: nil)
        try? await coordinator.retryFloor(operationID: operationID)

      case .invalidCredential, .heldPin1Unconfirmed:
        try? await coordinator.operationFailed(operationID: operationID)

      case .certificateUnavailable, .keyOrAlgorithmMismatch:
        try? await coordinator.requestInvalidOrUnsupported(operationID: operationID)
      }
    }

    /// Tells the holder which credential the retry floor kept from the card
    /// and how to recover it (§10.2).
    private func refuseAtRetryFloor(
      role: CredentialRole,
      verdict: RetryFloorVerdict,
      remaining: RetryCount?
    ) async {
      await inbox.inform(
        CredentialOutcomeMessage.floorRefusal(
          role: role, verdict: verdict, remaining: remaining))
    }

    internal func applyRejectedCredential(_ rejection: RappCardExecutor.Rejection) {
      switch rejection {
      case .cardAccessNumber:
        CardCredentialStore.forgetEveryCardAccessNumber()

      case .credential(.pin1, _):
        HeldPin1.shared.clear()

      case .credential(.pin2, _), .credential(.puk, _):
        break
      }
    }

    internal func invalid(
      _ operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      #if DEBUG
        DevErrorLog.report("operation answered requestInvalid", source: .app)
      #endif
      try? await coordinator.requestInvalidOrUnsupported(operationID: operationID)
    }

    internal func cancel(_ operationID: RappOperationIdentifier) async {
      if scs.turn == operationID { scs.clear() }
      travelAccess.removeValue(forKey: operationID)
      #if DEBUG
        HolderTrace.say(session: traceOrdinal, "cancel: one operation")
      #endif
      credentialCancellations.removeValue(forKey: operationID)?.trip()
      registrations.removeValue(forKey: operationID)
      signedWithHold.removeValue(forKey: operationID)
      pin1ByOperation.removeValue(forKey: operationID)
      pin2ByOperation.removeValue(forKey: operationID)
      promptedOperations.remove(operationID)
      await endUnlockWait(operationID)
      await TravelDisclosure.shared.cancel(session: session, operation: operationID)
      if let requestID = requestIDs.removeValue(forKey: operationID) {
        await inbox.cancel(requestID)
      }
    }
  }
#endif
