// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import RappEngine

  extension RappPhoneProxyDispatcher {
    internal func executeScs(
      _ identifier: RappOperationIdentifier,
      operation: RappOperationDriver.Operation,
      coordinator: RappConnectionCoordinator
    ) async {
      guard let request = scs.request, request.identifier == identifier,
        request.operation == operation, scs.entry != nil,
        let operationDeadline = try? await coordinator.scsDeadline(operationID: identifier)
      else {
        await invalid(identifier, coordinator: coordinator)
        return
      }
      let deadline = min(operationDeadline, request.authorization.agreementDeadline ?? .max)
      while scs.turn == identifier {
        let outcome = await spendScsEntry(request, deadline: deadline, coordinator: coordinator)
        switch outcome {
        case .result(let raw):
          await finishScs(request, signature: raw, coordinator: coordinator)
          return

        case .refusedBeforeCredentialTransmit(.expiredBeforeCredential):
          if RappPlatformClock().monotonicMilliseconds() > operationDeadline {
            try? await coordinator.expireUnstartedScs(operationID: identifier)
          } else {
            await invalid(identifier, coordinator: coordinator)
          }
          return

        case .rejected(let rejection):
          guard case .afterRefusal(let notice)? = pinRequest(after: outcome) else {
            await finishFailure(outcome, operationID: identifier, coordinator: coordinator)
            return
          }
          applyRejectedCredential(rejection)
          guard
            let pin = await askScs(
              request, notice: notice, deadline: deadline, coordinator: coordinator),
            scs.turn == identifier, request.isLive
          else { return }
          scs.entry = pin

        default:
          await finishFailure(outcome, operationID: identifier, coordinator: coordinator)
          return
        }
      }
    }

    /// The entry leaves the dispatcher before any card I/O.
    ///
    /// Only a lock
    /// proven to precede VERIFY can resume the same approval.
    private func spendScsEntry(
      _ request: PhoneScsRequest, deadline: UInt64, coordinator: RappConnectionCoordinator
    ) async -> RappCardExecutor.Outcome {
      let identifier = request.identifier
      guard let pin = scs.entry else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
      scs.entry = nil
      let timeout = loginTimeout(identifier, deadline: deadline, prompt: nil)
      defer { timeout.cancel() }
      while true {
        let unlocked = await awaitUnlock(
          operationID: identifier, action: request.action, coordinator: coordinator)
        guard RappPlatformClock().monotonicMilliseconds() <= deadline else {
          return .refusedBeforeCredentialTransmit(.expiredBeforeCredential)
        }
        guard unlocked, request.isLive, !Task.isCancelled,
          await holderReady(
            operationID: identifier, coordinator: coordinator, reportsProgress: true),
          await request.selection.isSelected, scs.turn == identifier, request.isLive
        else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
        let outcome = await RappCardExecutor.signScs(
          request, pin: pin,
          cardAccessNumber: resolvedCardAccessNumber(
            isReader: RappCardRoute.current.usesReader), deadline: deadline)
        if outcome != .refusedBeforeCredentialTransmit(.lockedBeforeCredential) { return outcome }
      }
    }

    private func finishScs(
      _ request: PhoneScsRequest, signature: Data, coordinator: RappConnectionCoordinator
    ) async {
      let identifier = request.identifier
      guard await request.selection.isSelected, request.isLive, !Task.isCancelled, !sessionEnded,
        scs.turn == identifier, credentialCancellations[identifier] === request.token
      else {
        try? await coordinator.cardError(operationID: identifier)
        return
      }
      do {
        try scs.custodian.finish(request.authorization, signature: signature)
      } catch {
        try? await coordinator.cardError(operationID: identifier)
        return
      }
      // A successful answer ends its own prompt, not the agreement it just made.
      scs.turn = nil
      scs.request = nil
      do {
        try await coordinator.completeSignature(operationID: identifier, signature: signature)
      } catch {
        scs.clear()
        await coordinator.close()
      }
    }
  }
#endif
