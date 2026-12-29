// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import UIKit

  extension RappPhoneProxyDispatcher {
    @MainActor
    private static func confirmedStream(_ session: UUID) -> Bool {
      guard let peer = PhonePersistentTokenRelay.shared.sessions[session] else { return false }
      if case .stream = peer.transport { return true }
      return false
    }

    @MainActor
    private static func current(_ source: PhoneTravelPermission.Source) -> Bool {
      let relay = PhonePersistentTokenRelay.shared
      guard !Task.isCancelled, relay.offersTravel(on: source.route, matching: source.certificate),
        let live = relay.sessions[source.session], live.isEstablished, !live.hasEnded,
        live.pairID == source.pairing, relay.sessionListening.withdrawal == nil
      else { return false }
      return true
    }

    @MainActor
    private static func permitted(_ attempt: PhoneTravelPermission.Attempt) -> Bool {
      current(attempt.source) && TravelDisclosure.shared.phone.permits(attempt)
    }

    @MainActor
    private static func registeredAccess(_ source: PhoneTravelPermission.Source)
      -> CardAccessNumber?
    {
      guard let expected = source.certificate,
        let selected = DocumentRegistry.shared.antennaRegistration(on: source.route),
        selected.registration.numbering == .citizen,
        RappCertificateFingerprint(certificate: selected.registration.certificate) == expected
      else { return nil }
      return TravelIdentity.accessNumber(for: selected)
    }

    @MainActor
    private static func ask(
      _ attempt: PhoneTravelPermission.Attempt,
      device: String,
      coordinator: RappConnectionCoordinator
    ) async -> TravelDisclosure.Decision? {
      let disclosure = TravelDisclosure.shared
      guard current(attempt.source), disclosure.phone.awaitingDecision(attempt) else { return nil }
      let saved = attempt.passport != nil || registeredAccess(attempt.source) != nil
      let sharing: TravelDisclosure.Sharing
      if attempt.image != nil {
        sharing = .approvedImage
      } else if attempt.includesImages {
        sharing = .withImages(hasAccess: saved)
      } else {
        sharing = .oneRead(hasAccess: saved)
      }
      let prompt = TravelDisclosure.Prompt(
        session: attempt.source.session, operation: attempt.operation, device: device,
        fields: attempt.fields, sharing: sharing)
      guard
        let value = await disclosure.ask(prompt, coordinator: coordinator),
        current(attempt.source), disclosure.phone.approve(attempt)
      else { return nil }
      return value
    }

    @MainActor
    private static func resolve(
      _ decision: TravelDisclosure.Decision, for attempt: PhoneTravelPermission.Attempt
    ) -> CardAccessNumber? {
      guard permitted(attempt) else { return nil }
      switch decision {
      case .entered(let number):
        guard attempt.passport == nil, attempt.prior == nil else { return nil }
        return number
      case .useLocalAccess:
        if let prior = attempt.prior { return prior.access }
        if attempt.passport != nil {
          return TravelDisclosure.shared.phone.passportAccess(for: attempt)
        }
        return registeredAccess(attempt.source)
      }
    }

    private func refuseTravel(
      _ attempt: PhoneTravelPermission.Attempt, coordinator: RappConnectionCoordinator
    ) async {
      await TravelDisclosure.shared.cancel(session: session, operation: attempt.operation)
      if await Self.current(attempt.source) {
        try? await coordinator.deny(operationID: attempt.operation)
      } else {
        try? await coordinator.cardError(operationID: attempt.operation)
      }
    }

    internal func requestTravel(
      _ request: RappTravelRequest,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      let target = PhoneTravelPermission.Source(
        session: session, pairing: pairID, route: RappCardRoute.current,
        certificate: request.certificate, confirmedStream: await Self.confirmedStream(session))
      guard !sessionEnded, await Self.current(target) else {
        // A rejected request must also retire any previous disclosure on this connection.
        await TravelDisclosure.shared.phone.cancel(session: session, operation: nil)
        try? await coordinator.requestInvalidOrUnsupported(operationID: operationID)
        return
      }
      await RappNearFieldSessionHolder.shared.closeSession(.promptShown)
      let attempt = await TravelDisclosure.shared.phone.begin(
        target, operation: operationID, fields: request.fields)
      do {
        guard !sessionEnded,
          let decision = await Self.ask(
            attempt, device: requesterName, coordinator: coordinator),
          !sessionEnded, await Self.permitted(attempt)
        else {
          await refuseTravel(attempt, coordinator: coordinator)
          return
        }
        travelAccess[operationID] = (attempt, decision)
        try await coordinator.approve(operationID: operationID)
      } catch {
        travelAccess.removeValue(forKey: operationID)
        await TravelDisclosure.shared.cancel(session: session, operation: operationID)
        try? await coordinator.operationFailed(operationID: operationID)
      }
    }

    internal func executeTravel(
      _ request: RappTravelRequest,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      let route = RappCardRoute.current
      guard !sessionEnded, let grant = travelAccess.removeValue(forKey: operationID),
        grant.approval.source.route == route, grant.approval.fields == request.fields,
        grant.approval.source.certificate == request.certificate,
        let selection = await DocumentRegistry.shared.phoneSelection(on: route),
        let source = selection.travelSource(matching: request.certificate)
      else {
        await TravelDisclosure.shared.cancel(session: session, operation: operationID)
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      guard await Self.permitted(grant.approval) else {
        await refuseTravel(grant.approval, coordinator: coordinator)
        return
      }
      let leaf = request.certificate == nil ? nil : selection.document?.certificates.auth?.leafDER
      do {
        try await TravelDisclosure.shared.run(session: session, operation: operationID) {
          let attempt = grant.approval
          guard let access = await Self.resolve(grant.decision, for: attempt) else {
            throw CancellationError()
          }
          let transfer = TravelTransfer(coordinator: coordinator, operation: operationID)
          let read = try await transfer.acquire(
            request, source: source, access: access, leaf: leaf, approval: attempt)
          try Task.checkCancellation()
          guard await Self.permitted(attempt) else { throw CancellationError() }
          try await coordinator.completeTravel(
            read.result, operationID: operationID,
            onDelivery: {
              guard Self.permitted(attempt) else { return }
              TravelDisclosure.shared.delivered(
                attempt, evidence: .init(access: access, securityObject: read.securityObject))
            },
            isCurrent: { Self.permitted(attempt) })
        }
      } catch {
        let allowed = await Self.permitted(grant.approval)
        await TravelDisclosure.shared.cancel(session: session, operation: operationID)
        let failure = error as? TravelDocumentReader.ReadError
        if !allowed, await Self.current(grant.approval.source) {
          try? await coordinator.deny(operationID: operationID)
        } else if allowed, failure == nil || failure == .readFailed {
          try? await coordinator.operationFailed(operationID: operationID)
        } else {
          try? await coordinator.cardError(operationID: operationID)
        }
      }
    }
  }
#endif
