// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD && REFINEID_LOCAL_CARD
  import CardCore
  import RappEngine
  import SwiftUI

  /// Only the holder can release a read to the paired requester.
  @MainActor
  internal final class TravelDisclosure: ObservableObject {
    internal final class Prompt: Identifiable, Sendable {
      internal let identifier = UUID()
      internal let session: UUID
      internal let operation: RappOperationIdentifier
      internal let device: String
      internal let fields: RappTravelRequest.Fields
      internal let hasAccess: Bool

      internal var labels: [String] {
        var items: [String] = []
        if fields.contains(.portrait) { items.append(String(localized: "Portrait")) }
        if fields.contains(.signature) { items.append(String(localized: "Signature image")) }
        for field in RappTravelDetail.documentOrder where fields.contains(field.selection) {
          items.append(TravelDocumentDetails.label(TravelDocumentFields.local(field)))
        }
        return items
      }

      internal init(
        session: UUID,
        operation: RappOperationIdentifier,
        device: String,
        fields: RappTravelRequest.Fields,
        hasAccess: Bool
      ) {
        self.session = session
        self.operation = operation
        self.device = device
        self.fields = fields
        self.hasAccess = hasAccess
      }
    }

    private struct Transfer {
      let session: UUID
      let operation: RappOperationIdentifier
      let task: Task<Void, any Error>
    }

    internal static let shared = TravelDisclosure()
    @Published internal private(set) var prompt: Prompt?
    private var decision: CheckedContinuation<CardAccessNumber?, Never>?
    private var reporter: RappConnectionCoordinator?
    @Published internal private(set) var ready = false
    private var stored: CardAccessNumber?
    private var transfer: Transfer?

    internal func run(
      session: UUID,
      operation: RappOperationIdentifier,
      body: @escaping @Sendable () async throws -> Void
    ) async throws {
      guard transfer == nil, !Task.isCancelled else { throw CancellationError() }
      let task = Task { try await body() }
      transfer = Transfer(session: session, operation: operation, task: task)
      defer { transfer = nil }
      try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    }

    internal func endPresentation() {
      if let prompt { resolve(prompt.identifier, allow: false, entered: nil) }
      stopReading()
    }

    internal func stopReading() {
      transfer?.task.cancel()
    }

    internal func appeared(_ request: Prompt) async {
      guard prompt === request, let reporter else { return }
      self.reporter = nil
      do {
        try await reporter.reportProgress(operationID: request.operation, event: .consentShown)
        if prompt === request { ready = true }
      } catch {
        resolve(request.identifier, allow: false, entered: nil)
      }
    }

    internal func ask(
      _ request: Prompt, access: CardAccessNumber?, coordinator: RappConnectionCoordinator
    ) async -> CardAccessNumber? {
      guard decision == nil, !Task.isCancelled else { return nil }
      return await withTaskCancellationHandler {
        await withCheckedContinuation { answer in
          reporter = coordinator
          decision = answer
          stored = access
          prompt = request
        }
      } onCancel: {
        Task { @MainActor in self.resolve(request.identifier, allow: false, entered: nil) }
      }
    }

    internal func cancel(session: UUID, operation: RappOperationIdentifier?) {
      if let transfer, transfer.session == session,
        operation == nil || transfer.operation == operation
      {
        transfer.task.cancel()
      }
      guard let prompt, prompt.session == session,
        operation == nil || prompt.operation == operation
      else { return }
      resolve(prompt.identifier, allow: false, entered: nil)
    }

    internal func resolve(_ identifier: UUID, allow: Bool, entered: CardAccessNumber?) {
      guard prompt?.identifier == identifier, !allow || ready else { return }
      let answer = decision
      let access = entered ?? stored
      ready = false
      reporter = nil
      stored = nil
      decision = nil
      prompt = nil
      answer?.resume(returning: allow ? access : nil)
    }
  }

#endif
