// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// One volatile disclosure permission, bound to a single monitored reader insertion.
  @MainActor
  internal final class PhoneTravelPermission {
    internal struct Source: Equatable, Sendable {
      internal let session: UUID
      internal let pairing: Data
      internal let route: CardSessionRoute
      internal let certificate: RappCertificateFingerprint?
      internal let confirmedStream: Bool
    }

    internal struct Evidence: Sendable, CustomReflectable {
      internal let access: CardAccessNumber
      internal let securityObject: Data

      internal var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }
    }

    internal struct Attempt: Sendable {
      fileprivate let token = UUID()
      internal let source: Source
      internal let operation: RappOperationIdentifier
      internal let fields: RappTravelRequest.Fields
      internal let prior: Evidence?

      internal var includesImages: Bool {
        source.confirmedStream && source.route.usesReader && fields == .details
      }

      internal var image: TravelDocumentMedia.Item? {
        guard prior != nil else { return nil }
        return Self.image(for: fields)
      }

      internal var payload: TravelDocumentReader.Payload? {
        guard let prior, let image else { return nil }
        return .image(image, securityObject: prior.securityObject)
      }

      fileprivate static func image(for fields: RappTravelRequest.Fields) -> TravelDocumentMedia
        .Item?
      {
        TravelDocumentMedia.Item.allCases.first { item in
          fields == RemoteTravelResult.fields(for: item)
        }
      }

    }

    private var grant: (source: Source, evidence: Evidence)?
    private var pending: Attempt?
    private var approved = false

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
        source: source, operation: operation, fields: fields, prior: matches ? grant?.evidence : nil
      )
      grant = nil
      pending = next
      approved = false
      return next
    }

    internal func awaitingDecision(_ attempt: Attempt) -> Bool {
      pending?.token == attempt.token && !approved
    }

    internal func approve(_ attempt: Attempt) -> Bool {
      guard awaitingDecision(attempt) else { return false }
      approved = true
      return true
    }

    internal func permits(_ attempt: Attempt) -> Bool {
      approved && pending?.token == attempt.token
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

    internal func interruptReader() {
      grant = nil
      if pending?.source.route.usesReader == true { pending = nil }
    }

    internal func reset() {
      pending = nil
      grant = nil
    }
  }
#endif
