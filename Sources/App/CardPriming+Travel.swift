// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation

  extension CardPriming {
    /// Keep the exclusive session alive across system registration.
    ///
    /// The priming queue owns the channel before and after registration.
    internal struct TravelRead: Sendable {
      private static let complete = 100

      internal let channel: RappHeldCardChannel
      private let registration: PrimeStore.Registration
      private let request: AntennaTravelCache.Read

      internal init?(
        opened: SmartCardChannel.OpenSession,
        operations: CardOperations,
        identity: Identity,
        request: AntennaTravelCache.Read?
      ) {
        guard identity.cardNumbering == .citizen, let request, request.isCurrent,
          let selected = PrimeStore.registration, selected.generation != nil,
          selected.numbering == .citizen, selected.chip == identity.chipSerial,
          selected.certificate == identity.certificate
        else { return nil }
        registration = selected
        self.request = request
        channel = RappHeldCardChannel(session: opened, operations: operations)
      }

      /// Losing the field, cancellation or missing files only omit the preview.
      @MainActor
      internal func capture(in execution: HoldExecution) async {
        let registry = DocumentRegistry.shared
        guard !Task.isCancelled, request.isCurrent,
          let selection = registry.antennaRegistration(on: registry.sessionRoute),
          selection.registration == registration
        else { return }
        let document = await withTaskCancellationHandler {
          try? await CardPriming.onCardQueue {
            try read(in: execution)
          }
        } onCancel: {
          request.cancellation.trip()
        }
        #if DEBUG
          ExtensionTrace.record(document == nil ? "travel: preview failed" : "travel: preview read")
        #endif
        guard let document, !Task.isCancelled, request.isCurrent,
          execution.session.originalCardIsPresent
        else { return }
        AntennaTravelCache.shared.remember(document, for: selection)
      }

      private func read(in execution: HoldExecution) throws -> TravelDocumentData {
        let session = execution.session
        guard request.isCurrent, session.originalCardIsPresent, registration.isCurrent
        else { throw CancellationError() }
        let start = execution.sheet.current.percentage
        var previous = start
        return try channel.operations.readSetupTravelImages(
          chip: registration.chip, certificate: registration.certificate
        ) { event in
          guard request.isCurrent, session.originalCardIsPresent else { throw CancellationError() }
          // Use only the remainder of setup. Completion belongs to the
          // setup result after the local integrity checks have returned.
          let percentage = start + (Self.complete - start) * event.accepted / event.total
          guard percentage > previous, percentage < Self.complete else { return }
          previous = percentage
          session.update(
            message: NearFieldMeter.travel(NearFieldOperation.setup.title, received: percentage))
        }
      }
    }
  }
#endif
