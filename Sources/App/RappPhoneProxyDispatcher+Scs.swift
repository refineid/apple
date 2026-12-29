// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import RappEngine

  extension RappPhoneProxyDispatcher {
    /// One custodian per authenticated pairing session.
    ///
    /// Only a verified begin
    /// can leave an agreement behind when the current card turn is over.
    internal struct ScsSession {
      internal static var enabled: Bool {
        #if DEBUG
          ProcessInfo.processInfo.arguments.contains("--test-scs-custodian")
        #else
          false
        #endif
      }

      internal let custodian = ScsCustodian()
      internal var offer: PhonePersistentTokenRelay.SigningLifetime?
      internal var turn: RappOperationIdentifier?
      internal var request: PhoneScsRequest?
      internal var entry: RappCardExecutor.SigningPin?

      internal mutating func clear() {
        request?.token.trip()
        entry = nil
        request = nil
        turn = nil
        offer = nil
        custodian.clear()
      }
    }

    /// Withdraw the old offer immediately, even while the holder is deciding.
    internal func revokeScs(
      _ offer: PhonePersistentTokenRelay.SigningLifetime, coordinator: RappConnectionCoordinator
    ) async {
      guard scs.offer === offer else { return }
      let turn = scs.turn
      scs.clear()
      if let turn {
        await cancel(turn)
        try? await coordinator.cardError(operationID: turn)
      }
    }

    internal func inspectScs(
      _ identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      offer: PhonePersistentTokenRelay.SigningLifetime?,
      coordinator: RappConnectionCoordinator
    ) async {
      guard ScsSession.enabled, !sessionEnded, let binding = operation.scs,
        let offer, offer.isActive, scs.turn == nil
      else {
        await invalid(identifier, coordinator: coordinator)
        return
      }
      if scs.offer !== offer { scs.clear() }
      scs.offer = offer
      scs.turn = identifier
      let token = WebEidCancellation()
      credentialCancellations[identifier] = token
      let deadline: UInt64?
      if case .begin = binding.form {
        guard let limit = try? await coordinator.scsAgreementDeadline(operationID: identifier)
        else {
          await invalid(identifier, coordinator: coordinator)
          return
        }
        deadline = limit
      } else {
        deadline = nil
      }
      guard
        await awaitUnlock(
          operationID: identifier, requiresPin2: binding.kind == .signature,
          coordinator: coordinator)
      else { return }
      guard
        let selection = await PhoneScsRequest.Selection.resolve(
          binding: binding, lifetime: offer, qualified: selectedSigningOffer),
        scs.turn == identifier, !token.isCancelled, !Task.isCancelled,
        let expiry = try? await coordinator.scsDeadline(operationID: identifier),
        let authorization = try? scs.custodian.prepare(
          operationID: identifier, operation: operation,
          certificates: (selection.authentication.leafDER, selection.leaf),
          epoch: offer.identifier, agreementDeadline: min(deadline ?? expiry, expiry)),
        let request = PhoneScsRequest(
          identifier: identifier, operation: operation, selection: selection,
          authorization: authorization, token: token), request.isLive
      else {
        await invalid(identifier, coordinator: coordinator)
        return
      }
      scs.request = request
      try? await coordinator.prerequisitesComplete(operationID: identifier)
    }

    internal func approveScs(
      _ identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      coordinator: RappConnectionCoordinator
    ) async {
      guard let request = scs.request, request.identifier == identifier,
        request.operation == operation, scs.entry == nil
      else {
        await invalid(identifier, coordinator: coordinator)
        return
      }
      guard
        let pin = await askScs(
          request, notice: nil, deadline: request.authorization.agreementDeadline,
          coordinator: coordinator)
      else { return }
      guard scs.turn == identifier, request.isLive else {
        try? await coordinator.cardError(operationID: identifier)
        return
      }
      scs.entry = pin
      try? await coordinator.approve(operationID: identifier)
    }

    /// First prompt or an explicit replacement after a definite PIN refusal.
    ///
    /// Each uses only the evidence frozen at admission.
    internal func askScs(
      _ request: PhoneScsRequest,
      notice: String?,
      deadline: UInt64?,
      coordinator: RappConnectionCoordinator
    ) async -> RappCardExecutor.SigningPin? {
      let identifier = request.identifier
      let prompt = RappAuthorizationRequest(
        requestID: requestID(for: identifier), requester: requesterName,
        action: request.action, documentNames: [], notice: notice)
      let timeout = deadline.map { limit in
        loginTimeout(identifier, deadline: limit, prompt: prompt.requestID)
      }
      defer { timeout?.cancel() }
      await RappNearFieldSessionHolder.shared.closeSession(.promptShown)
      guard
        await awaitUnlock(
          operationID: identifier, action: request.action, coordinator: coordinator),
        await request.selection.isSelected, request.isLive, !Task.isCancelled
      else {
        try? await coordinator.cardError(operationID: identifier)
        return nil
      }
      if promptedOperations.insert(identifier).inserted {
        try? await coordinator.reportProgress(operationID: identifier, event: .consentShown)
      }
      guard scs.turn == identifier, request.isLive, !Task.isCancelled else {
        try? await coordinator.cardError(operationID: identifier)
        return nil
      }
      let decision = await inbox.ask(prompt)
      guard request.isLive, !Task.isCancelled, scs.turn == identifier else {
        try? await coordinator.cardError(operationID: identifier)
        return nil
      }
      guard
        let pin = PhoneScsRequest.freshPin(
          for: request.authorization.purpose, decision: decision)
      else {
        try? await coordinator.deny(operationID: identifier)
        return nil
      }
      return pin
    }
  }
#endif
