// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import UIKit

  extension RappPhoneProxyDispatcher {
    @MainActor
    private static func registration(
      on route: CardSessionRoute, matching expected: RappCertificateFingerprint?
    ) -> PhoneTravelPermission.Registration? {
      let registry = DocumentRegistry.shared
      guard let expected, route.isCurrent, let saved = registry.savedPersonalRegistration,
        let generation = saved.generation, saved.numbering == .citizen,
        RappCertificateFingerprint(certificate: saved.certificate) == expected
      else { return nil }
      if case .reader(let choice) = route {
        guard let slot = registry.bindings.first(where: { $0.value == choice.document }),
          case .allowStoredCan(let reader) = TravelDocumentReader.attachedCardAutoReadPolicy(
            slotName: slot.key, registry: registry)
        else { return nil }
        return .init(generation: generation, reader: reader)
      }
      return .init(generation: generation, reader: nil)
    }

    @MainActor
    private static func target(
      session: UUID,
      pairing: Data,
      route: CardSessionRoute,
      certificate: RappCertificateFingerprint?
    ) -> PhoneTravelPermission.Source? {
      let relay = PhonePersistentTokenRelay.shared
      guard !Task.isCancelled, let peer = relay.sessions[session],
        peer.isEstablished, !peer.hasEnded, peer.pairID == pairing,
        relay.sessionListening.withdrawal == nil,
        relay.offersTravel(on: route, matching: certificate)
      else { return nil }
      let stream: Bool
      if case .stream = peer.transport {
        stream = true
      } else {
        stream = false
      }
      let binding = registration(on: route, matching: certificate)
      guard certificate == nil || route.usesReader || binding != nil else { return nil }
      let source = PhoneTravelPermission.Source(
        session: session, pairing: pairing, route: route, certificate: certificate,
        confirmedStream: stream, registration: binding)
      return TravelDisclosure.shared.phone.select(source)
    }

    @MainActor
    private static func current(_ source: PhoneTravelPermission.Source) -> Bool {
      target(
        session: source.session, pairing: source.pairing, route: source.route,
        certificate: source.certificate) == source
    }

    @MainActor
    private static func permitted(_ attempt: PhoneTravelPermission.Attempt) -> Bool {
      current(attempt.source) && TravelDisclosure.shared.phone.permits(attempt)
    }

    @MainActor
    private static func registeredAccess(_ source: PhoneTravelPermission.Source)
      -> CardAccessNumber?
    {
      guard !source.route.usesReader, let binding = source.registration,
        registration(on: source.route, matching: source.certificate) == binding,
        let number = CardCredentialStore.cardAccessNumber(),
        registration(on: source.route, matching: source.certificate) == binding
      else { return nil }
      return number
    }

    @MainActor
    private static func authorize(
      _ attempt: PhoneTravelPermission.Attempt,
      device: String,
      coordinator: RappConnectionCoordinator
    ) async throws -> TravelDisclosure.Decision? {
      let disclosure = TravelDisclosure.shared
      guard current(attempt.source), disclosure.phone.awaitingDecision(attempt) else { return nil }
      let decision = try await disclosure.phone.decide(
        attempt, savedAccess: registeredAccess(attempt.source) != nil,
        automatic: {
          try await coordinator.reportProgress(operationID: attempt.operation, event: .consentShown)
        },
        enter: {
          let prompt = TravelDisclosure.Prompt(
            session: attempt.source.session, operation: attempt.operation, device: device,
            fields: attempt.fields, hasAccess: false)
          return await disclosure.ask(prompt, coordinator: coordinator)
        })
      guard let decision, current(attempt.source), disclosure.phone.approve(attempt) else {
        return nil
      }
      return decision
    }

    @MainActor
    private static func resolve(
      _ decision: TravelDisclosure.Decision, for attempt: PhoneTravelPermission.Attempt
    ) -> (number: CardAccessNumber, borrowedFrom: ReaderAttachment.Borrow?)? {
      guard permitted(attempt) else { return nil }
      switch decision {
      case .entered(let number):
        guard attempt.passport == nil else { return nil }
        return (number, nil)
      case .useLocalAccess(let borrow):
        if attempt.source.route.usesReader {
          guard let reader = attempt.source.reader, let borrow, borrow.attachment === reader,
            borrow.lease.isCurrent, let number = reader.accessNumber
          else {
            return nil
          }
          return (number, borrow)
        }
        let number =
          attempt.passport != nil
          ? TravelDisclosure.shared.phone.passportAccess(for: attempt)
          : registeredAccess(attempt.source)
        return number.map { ($0, nil) }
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
      guard !sessionEnded,
        let target = await Self.target(
          session: session, pairing: pairID, route: RappCardRoute.current,
          certificate: request.certificate)
      else {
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
          let decision = try await Self.authorize(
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
          let transfer = TravelTransfer(
            coordinator: coordinator, operation: operationID, borrowedFrom: access.borrowedFrom)
          let read = try await transfer.acquire(
            request, source: source, access: access.number, leaf: leaf, approval: attempt)
          try Task.checkCancellation()
          guard await Self.permitted(attempt) else { throw CancellationError() }
          try await coordinator.completeTravel(
            read.result, operationID: operationID,
            onDelivery: {
              guard Self.permitted(attempt) else { return }
              TravelDisclosure.shared.phone.delivered(
                attempt, evidence: .init(securityObject: read.securityObject))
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
