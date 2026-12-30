// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD && REFINEID_LOCAL_CARD
  import CardCore
  import RappEngine
  import SwiftUI

  /// Owns the local CAN entry and the lifetime of an approved travel read.
  @MainActor
  internal final class TravelDisclosure: ObservableObject {
    /// Approval of local access carries no credential.
    internal enum Decision: Sendable {
      case entered(CardAccessNumber)
      case useLocalAccess(ReaderAttachment.Borrow?)
    }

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

    #if os(iOS)
      internal struct ReaderProgress {
        internal let session: UUID
        internal let operation: RappOperationIdentifier
        internal let percentage: Int
      }

    #endif

    internal static let shared = TravelDisclosure()
    #if os(iOS)
      internal let phone = PhoneTravelPermission(model: .shared)
      @Published internal private(set) var readerProgress: ReaderProgress?
    #endif
    @Published internal private(set) var prompt: Prompt?
    private var decision: CheckedContinuation<Decision?, Never>?
    private var reporter: RappConnectionCoordinator?
    @Published internal private(set) var ready = false
    private var transfer: Transfer?

    internal func run(
      session: UUID,
      operation: RappOperationIdentifier,
      body: @escaping @Sendable () async throws -> Void
    ) async throws {
      guard transfer == nil, !Task.isCancelled else { throw CancellationError() }
      let task = Task { try await body() }
      transfer = Transfer(session: session, operation: operation, task: task)
      defer {
        transfer = nil
        #if os(iOS)
          readerProgress = nil
        #endif
      }
      try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    }

    internal func endPresentation() {
      #if os(iOS)
        readerProgress = nil
        phone.reset()
      #endif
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
        guard prompt === request else { return }
        ready = true
      } catch {
        resolve(request.identifier, allow: false, entered: nil)
      }
    }

    internal func ask(
      _ request: Prompt, coordinator: RappConnectionCoordinator
    ) async -> Decision? {
      guard prompt == nil, decision == nil, !Task.isCancelled else { return nil }
      return await withTaskCancellationHandler {
        await withCheckedContinuation { answer in
          reporter = coordinator
          decision = answer
          prompt = request
        }
      } onCancel: {
        Task { @MainActor in self.resolve(request.identifier, allow: false, entered: nil) }
      }
    }

    #if os(iOS)
      internal func interruptReader() {
        guard let attempt = phone.interruptReader() else { return }
        cancel(session: attempt.source.session, operation: attempt.operation)
      }

      internal func report(_ value: Int, for attempt: PhoneTravelPermission.Attempt) {
        guard attempt.source.route.usesReader, phone.permits(attempt),
          transfer?.session == attempt.source.session, transfer?.operation == attempt.operation
        else { return }
        readerProgress = ReaderProgress(
          session: attempt.source.session, operation: attempt.operation, percentage: value)
      }
    #endif

    internal func cancel(session: UUID, operation: RappOperationIdentifier?) {
      #if os(iOS)
        phone.cancel(session: session, operation: operation)
      #endif
      if let transfer, transfer.session == session,
        operation == nil || transfer.operation == operation
      {
        transfer.task.cancel()
        #if os(iOS)
          readerProgress = nil
        #endif
      }
      guard let prompt, prompt.session == session,
        operation == nil || prompt.operation == operation
      else { return }
      resolve(prompt.identifier, allow: false, entered: nil)
    }

    internal func resolve(_ identifier: UUID, allow: Bool, entered: CardAccessNumber?) {
      guard let request = prompt, request.identifier == identifier,
        !allow || ready
      else { return }
      if !allow {
        #if os(iOS)
          phone.cancel(session: request.session, operation: request.operation)
        #endif
        if transfer?.session == request.session, transfer?.operation == request.operation {
          stopReading()
        }
      }
      let answer = decision
      let access: Decision? =
        request.hasAccess ? .useLocalAccess(nil) : entered.map(Decision.entered)
      ready = false
      reporter = nil
      decision = nil
      prompt = nil
      answer?.resume(returning: allow ? access : nil)
    }
  }

#endif
