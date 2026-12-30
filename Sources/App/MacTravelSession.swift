// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// Each routed connection has its own approval and cancellation lifetime.
  ///
  /// This role never dispatches to a credential or signing handler.
  @MainActor
  internal final class MacTravelSession {
    private var identifier = UUID()
    private let pairID: Data
    private var device: String
    private let server: any MacTravelProvider
    internal let coordinator: RappConnectionCoordinator
    private var operation: RappOperationIdentifier?
    private var decision: TravelDisclosure.Decision?
    private var attachment: ReaderAttachment?
    private var step: Task<Void, Never>?
    private var ended = false

    internal init(
      pairID: Data,
      device: String,
      server: any MacTravelProvider,
      coordinator: RappConnectionCoordinator
    ) {
      self.pairID = pairID
      self.device = device
      self.server = server
      self.coordinator = coordinator
    }

    internal static func supports(
      kind: RappOperationDriver.OperationKind, request: RappTravelRequest?
    ) -> Bool {
      guard kind == .readTravel, let request else { return false }
      return request.certificate == nil
    }

    internal func run() async {
      for await event in coordinator.events {
        // A revocation can cross our withdrawal after this session stopped.
        if case .closed(let reason) = event {
          if reason.peerRevokedPairing { server.revoke(pairID) }
          break
        }
        if !ended { await receive(event) }
      }
      stop()
    }

    private func receive(_ event: RappConnectionCoordinator.Event) async {
      switch event {
      case .established:
        await announce()
      case .inspectPrerequisites(let token, let request):
        await reserve(token, for: request)
      case .awaitUserApproval(let token, let request):
        await requireApproval(token, for: request)
      case .executeCardCommand(let token, let request):
        await execute(token, for: request)
      case .executeSafeRead(let token, _):
        try? await coordinator.requestInvalidOrUnsupported(operationID: token)
      case .answered(let token), .completed(let token, _), .terminal(let token, _),
        .operationEnded(.dropped(let token)), .operationEnded(.cardExchangeContinues(let token)):
        if token == operation { finish() }
      case .peerNamed(let name):
        device = name.text
        server.peerNamed(name)
      case .progress, .travelProgress, .cardStatus, .closed:
        break
      }
    }

    private func announce() async {
      do {
        try await coordinator.reportCardStatus(
          RappCardStatus(
            card: .absent, reader: .attached, signing: .unavailable, travel: true, cardTravel: false
          ))
      } catch {
        await coordinator.close()
      }
    }

    private func requireApproval(
      _ token: RappOperationIdentifier, for request: RappOperationDriver.Operation
    ) async {
      guard let scan = request.travel, active(token) else {
        try? await coordinator.deny(operationID: token)
        return
      }
      step = Task { await self.ask(token, request: scan) }
    }

    private func reserve(
      _ token: RappOperationIdentifier, for request: RappOperationDriver.Operation
    ) async {
      guard Self.supports(kind: request.kind, request: request.travel), server.available,
        operation == nil
      else {
        try? await coordinator.requestInvalidOrUnsupported(operationID: token)
        return
      }
      identifier = UUID()
      operation = token
      step = Task { await self.reserve(token) }
    }

    private func execute(
      _ token: RappOperationIdentifier, for request: RappOperationDriver.Operation
    ) async {
      guard let scan = request.travel, active(token), let decision,
        let attachment, attachment === server.attachment
      else {
        try? await coordinator.cardError(operationID: token)
        return
      }
      self.decision = nil
      step = Task {
        guard active(token) else {
          try? await coordinator.cardError(operationID: token)
          return
        }
        switch decision {
        case .entered(let number):
          await read(token, request: scan, number: number, borrowedFrom: nil)
        case .useLocalAccess(let borrow):
          guard let borrow, borrow.attachment === attachment, borrow.lease.isCurrent,
            let number = attachment.accessNumber
          else {
            try? await coordinator.cardError(operationID: token)
            return
          }
          await read(token, request: scan, number: number, borrowedFrom: borrow)
        }
      }
    }

    internal func stop() {
      ended = true
      finish()
    }

    private func finish() {
      guard let token = operation else { return }
      operation = nil
      decision = nil
      attachment = nil
      server.disclosure.cancel(session: identifier, operation: token)
      let running = step
      step = nil
      running?.cancel()
      let queue = server.queue
      if queue.holder == identifier {
        Task { [identifier] in
          await running?.value
          queue.leave(identifier)
        }
      } else {
        queue.leave(identifier)
      }
    }

    private func active(_ token: RappOperationIdentifier) -> Bool {
      guard !ended, !Task.isCancelled, token == operation, server.available else { return false }
      guard let attachment else { return true }
      return attachment.isCurrent && attachment === server.attachment
    }

    private func reserve(_ token: RappOperationIdentifier) async {
      guard !Task.isCancelled else { return }
      let granted = await server.queue.take(identifier) { [coordinator] in
        try? await coordinator.reportProgress(operationID: token, event: .queued)
      }
      guard granted, active(token) else {
        try? await coordinator.cardError(operationID: token)
        return
      }
      try? await coordinator.prerequisitesComplete(operationID: token)
    }

    private func ask(_ token: RappOperationIdentifier, request: RappTravelRequest) async {
      do {
        guard active(token), let selected = server.attachment else {
          try? await coordinator.cardError(operationID: token)
          return
        }
        let answer: TravelDisclosure.Decision?
        if selected.accessNumber != nil {
          let borrow = selected.borrow
          try await coordinator.reportProgress(operationID: token, event: .consentShown)
          answer = borrow.lease.isCurrent ? .useLocalAccess(borrow) : nil
        } else {
          let prompt = TravelDisclosure.Prompt(
            session: identifier, operation: token, device: device, fields: request.fields,
            hasAccess: false)
          answer = await server.disclosure.ask(prompt, coordinator: coordinator)
        }
        guard let answer, active(token), selected === server.attachment else {
          try? await coordinator.deny(operationID: token)
          return
        }
        attachment = selected
        decision = answer
        try await coordinator.approve(operationID: token)
      } catch {
        try? await coordinator.operationFailed(operationID: token)
      }
    }

    private func readCard(
      _ request: RappTravelRequest,
      token: RappOperationIdentifier,
      number: CardAccessNumber,
      borrowedFrom: ReaderAttachment.Borrow?
    ) async throws -> RappTravelResult {
      let transfer = TravelTransfer(
        coordinator: coordinator, operation: token, borrowedFrom: borrowedFrom)
      return try await server.read(request, via: transfer, access: number)
    }

    private func read(
      _ token: RappOperationIdentifier,
      request: RappTravelRequest,
      number: CardAccessNumber,
      borrowedFrom: ReaderAttachment.Borrow?
    ) async {
      guard active(token) else {
        try? await coordinator.cardError(operationID: token)
        return
      }
      do {
        try await server.disclosure.run(session: identifier, operation: token) { [self] in
          guard await active(token) else { throw CancellationError() }
          let result = try await readCard(
            request, token: token, number: number, borrowedFrom: borrowedFrom)
          guard await active(token) else { throw CancellationError() }
          try await coordinator.completeTravel(result, operationID: token) {
            @MainActor [weak self] in
            self?.active(token) == true
          }
        }
      } catch let error as TravelDocumentReader.ReadError where error != .readFailed {
        try? await coordinator.cardError(operationID: token)
      } catch {
        try? await coordinator.operationFailed(operationID: token)
      }
    }
  }
#endif
