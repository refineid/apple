// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// Local access is bound to the paired request and the selected document.
  @MainActor
  internal final class PhoneTravelPermission {
    internal struct Registration: Equatable, Sendable {
      internal let generation: UUID
      internal let reader: TravelDocumentReader.StoredAccess?
    }

    internal struct Source: Equatable, Sendable {
      internal let session: UUID
      internal let pairing: Data
      internal let route: CardSessionRoute
      internal let certificate: RappCertificateFingerprint?
      internal let confirmedStream: Bool
      internal var reader: ReaderAttachment?
      internal var registration: Registration?
      internal var passport: TravelDocumentModel.Passport?
    }

    internal struct Evidence: Sendable, CustomReflectable {
      internal let securityObject: Data

      internal var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }
    }

    internal struct Attempt: Sendable {
      fileprivate let token = UUID()
      internal let source: Source
      internal let operation: RappOperationIdentifier
      internal let fields: RappTravelRequest.Fields
      internal let prior: Evidence?
      internal var passport: TravelDocumentModel.Passport? { source.passport }

      internal var includesImages: Bool {
        source.confirmedStream && source.route.usesReader && fields == .details
      }

      internal var image: TravelDocumentMedia.Item? {
        guard prior != nil else { return nil }
        return Self.image(for: fields)
      }

      internal var payload: TravelDocumentReader.Payload? {
        guard let prior, let image else { return nil }
        return .image(
          image, securityObject: prior.securityObject, storedAccess: source.registration?.reader)
      }

      fileprivate static func image(for fields: RappTravelRequest.Fields) -> TravelDocumentMedia
        .Item?
      {
        TravelDocumentMedia.Item.allCases.first { item in
          fields == RemoteTravelResult.fields(for: item)
        }
      }

    }

    private let model: TravelDocumentModel
    private var grant: (source: Source, evidence: Evidence)?
    private var pending: Attempt?
    private var approved = false

    internal init(model: TravelDocumentModel) {
      self.model = model
    }

    /// Capture the open passport (or its absence) before closing the NFC session can suspend.
    internal func select(_ source: Source) -> Source {
      var selected = source
      selected.reader = model.registry.travelAttachment(on: source.route)
      selected.passport = source.certificate == nil ? model.openPassport(on: source.route) : nil
      return selected
    }

    internal func passportAccess(for attempt: Attempt) -> CardAccessNumber? {
      guard attempt.passport != nil, permits(attempt) else { return nil }
      return model.state(for: nil).access?.number
    }

    /// Only the original checked read supplies an immediate result and its byte count.
    internal func openRead(for attempt: Attempt) -> TravelDocumentReader.Capture? {
      guard let passport = attempt.passport, permits(attempt) else { return nil }
      let state = model.state(for: nil)
      guard let document = state.document, document.sodBytes == passport.securityObject,
        let terminal = state.terminal, terminal.accepted == terminal.total
      else { return nil }
      return .init(document: document, terminal: terminal)
    }

    private func current(_ attempt: Attempt) -> Bool {
      pending?.token == attempt.token && attempt.source == select(attempt.source)
    }

    /// An identity change alone cannot interrupt a standalone scan on the same antenna.
    internal func withdrawn(by status: RappCardStatus) -> Bool {
      guard let source = pending?.source ?? grant?.source else { return false }
      return !status.offersTravel(matching: source.certificate)
    }

    /// Consume the previous decision even if the new operation fails or is refused.
    internal func begin(
      _ source: Source, operation: RappOperationIdentifier, fields: RappTravelRequest.Fields
    ) -> Attempt {
      let matches = grant?.source == source && Attempt.image(for: fields) != nil
      let next = Attempt(
        source: source, operation: operation, fields: fields,
        prior: matches ? grant?.evidence : nil)
      grant = nil
      pending = next
      approved = false
      return next
    }

    internal func awaitingDecision(_ attempt: Attempt) -> Bool {
      current(attempt) && !approved
    }

    /// A live local source advances the same wire phase as a visible CAN entry.
    ///
    /// After suspension the caller must still check the pairing and offer.
    internal func decide(
      _ attempt: Attempt,
      savedAccess: Bool,
      automatic: @MainActor () async throws -> Void,
      enter: @MainActor () async -> TravelDisclosure.Decision?
    ) async throws -> TravelDisclosure.Decision? {
      guard !Task.isCancelled, awaitingDecision(attempt) else { return nil }
      let decision: TravelDisclosure.Decision?
      if attempt.passport != nil || attempt.source.reader?.accessNumber != nil
        || (!attempt.source.route.usesReader && attempt.source.registration != nil && savedAccess)
      {
        let borrow = attempt.source.reader?.borrow
        try await automatic()
        guard borrow?.lease.isCurrent != false else { return nil }
        decision = .useLocalAccess(borrow)
      } else {
        decision = await enter()
      }
      guard !Task.isCancelled, awaitingDecision(attempt) else { return nil }
      return decision
    }

    internal func approve(_ attempt: Attempt) -> Bool {
      guard awaitingDecision(attempt) else { return false }
      approved = true
      return true
    }

    internal func permits(_ attempt: Attempt) -> Bool {
      approved && current(attempt)
    }

    /// Called only after approval, hash validation and successful transport completion.
    internal func delivered(_ attempt: Attempt, evidence: Evidence) {
      guard permits(attempt) else { return }
      pending = nil
      guard !evidence.securityObject.isEmpty,
        attempt.includesImages
          || (attempt.image != nil && attempt.prior?.securityObject == evidence.securityObject)
      else { return }
      grant = (attempt.source, evidence)
    }

    internal func cancel(session: UUID, operation: RappOperationIdentifier?) {
      if operation == nil, grant?.source.session == session { grant = nil }
      if pending?.source.session == session, operation == nil || pending?.operation == operation {
        pending = nil
      }
    }

    @discardableResult
    internal func interruptReader() -> Attempt? {
      grant = nil
      guard let attempt = pending, attempt.source.route.usesReader else { return nil }
      pending = nil
      return attempt
    }

    internal func reset() {
      pending = nil
      grant = nil
    }
  }
#endif
