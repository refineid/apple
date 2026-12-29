// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD && REFINEID_LOCAL_CARD
  import CardCore
  import RappEngine
  import SwiftUI

  /// Only the holder can release a read to the paired requester.
  @MainActor
  internal final class TravelDisclosure: ObservableObject {
    /// Approval of local access carries no credential.
    internal enum Decision: Sendable {
      case entered(CardAccessNumber)
      case useLocalAccess
    }

    internal enum Sharing: Sendable {
      case approvedImage
      case oneRead(hasAccess: Bool)
      case withImages(hasAccess: Bool)
    }

    internal final class Prompt: Identifiable, Sendable {
      internal let identifier = UUID()
      internal let session: UUID
      internal let operation: RappOperationIdentifier
      internal let device: String
      internal let fields: RappTravelRequest.Fields
      internal let sharing: Sharing

      internal var hasAccess: Bool {
        switch sharing {
        case .approvedImage:
          true
        case .oneRead(let access), .withImages(let access):
          access
        }
      }

      internal var automatic: Bool {
        if case .approvedImage = sharing { return true }
        return false
      }

      internal var labels: [String] {
        var items: [String] = []
        if fields.contains(.portrait) { items.append(String(localized: "Portrait")) }
        if fields.contains(.signature) { items.append(String(localized: "Signature image")) }
        for field in RappTravelDetail.documentOrder where fields.contains(field.selection) {
          items.append(TravelDocumentDetails.label(TravelDocumentFields.local(field)))
        }
        return items
      }

      internal convenience init(
        session: UUID,
        operation: RappOperationIdentifier,
        device: String,
        fields: RappTravelRequest.Fields,
        hasAccess: Bool
      ) {
        self.init(
          session: session, operation: operation, device: device, fields: fields,
          sharing: .oneRead(hasAccess: hasAccess))
      }

      internal init(
        session: UUID,
        operation: RappOperationIdentifier,
        device: String,
        fields: RappTravelRequest.Fields,
        sharing: Sharing
      ) {
        self.session = session
        self.operation = operation
        self.device = device
        self.fields = fields
        self.sharing = sharing
      }
    }

    private struct Transfer {
      let session: UUID
      let operation: RappOperationIdentifier
      let task: Task<Void, any Error>
    }

    internal static let shared = TravelDisclosure()
    #if os(iOS)
      internal let phone = PhoneTravelPermission(model: .shared)
    #endif
    @Published internal private(set) var percentage: Int?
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
      defer { transfer = nil }
      try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    }

    internal func endPresentation() {
      #if os(iOS)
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
        if request.automatic {
          let answer = decision
          decision = nil
          answer?.resume(returning: .useLocalAccess)
        }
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
      /// Close the live image disclosure in the same actor turn that renews permission.
      internal func delivered(
        _ attempt: PhoneTravelPermission.Attempt, evidence: PhoneTravelPermission.Evidence
      ) {
        guard phone.permits(attempt) else { return }
        if attempt.image != nil {
          guard prompt?.session == attempt.source.session, prompt?.operation == attempt.operation,
            prompt?.automatic == true
          else { return }
          percentage = nil
          ready = false
          prompt = nil
        }
        phone.delivered(attempt, evidence: evidence)
      }

      internal func report(_ value: Int, for attempt: PhoneTravelPermission.Attempt) {
        guard phone.permits(attempt), prompt?.automatic == true else { return }
        percentage = value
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
      }
      guard let prompt, prompt.session == session,
        operation == nil || prompt.operation == operation
      else { return }
      resolve(prompt.identifier, allow: false, entered: nil)
    }

    internal func resolve(_ identifier: UUID, allow: Bool, entered: CardAccessNumber?) {
      guard let request = prompt, request.identifier == identifier,
        !allow || (ready && !request.automatic)
      else { return }
      if !allow {
        #if os(iOS)
          phone.cancel(session: request.session, operation: request.operation)
        #endif
        if transfer?.session == request.session, transfer?.operation == request.operation {
          stopReading()
        }
      }
      percentage = nil
      let answer = decision
      let access: Decision? = request.hasAccess ? .useLocalAccess : entered.map(Decision.entered)
      ready = false
      reporter = nil
      decision = nil
      prompt = nil
      answer?.resume(returning: allow ? access : nil)
    }
  }

#endif
