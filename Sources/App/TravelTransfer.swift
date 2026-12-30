// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// Local chip data is projected onto the approved fields before entering RAPP.
  internal struct TravelTransfer {
    internal struct Capture: Sendable {
      internal let result: RappTravelResult
      internal let securityObject: Data
    }

    internal let coordinator: RappConnectionCoordinator
    internal let operation: RappOperationIdentifier
    internal var borrowedFrom: ReaderAttachment.Borrow?

    internal static func project(_ document: TravelDocumentData, for request: RappTravelRequest)
      throws
      -> RappTravelResult
    {
      let fields = request.fields
      guard let integrity = document.sodIntegrity, integrity.allMatched,
        integrity.matchedGroups.contains(.dg1), let mrz = document.parsedMrz
      else { throw CancellationError() }
      let portrait =
        fields.contains(.portrait)
        ? try checkedImage(document.faceImage, group: .dg2, integrity: integrity) : nil
      let listed = document.dataGroups.contains(.dg7)
      let availability: RappTravelResult.SignatureAvailability = listed ? .available : .unavailable
      let signature =
        fields.contains(.signature) && listed
        ? try checkedImage(document.signatureImage, group: .dg7, integrity: integrity) : nil
      guard
        let result = RappTravelResult(
          request: request, portrait: portrait, signature: signature,
          signatureAvailability: fields == .details ? availability : nil,
          details: TravelDocumentFields.project(mrz, fields: fields))
      else { throw CancellationError() }
      return result
    }

    private static func checkedImage(
      _ candidate: TravelDocumentImage?, group: DataGroupNumber, integrity: TravelDocumentIntegrity
    ) throws -> Data {
      guard integrity.matchedGroups.contains(group), let candidate,
        TravelDocumentImageRenderer.decode(candidate) != nil
      else { throw CancellationError() }
      return candidate.bytes
    }

    /// Reuse only fields verified together in the open local passport read.
    ///
    /// A later separately loaded image cannot borrow that read's final count.
    @MainActor
    internal static func openPassport(
      _ request: RappTravelRequest,
      approval: PhoneTravelPermission.Attempt,
      permission: PhoneTravelPermission
    ) -> (capture: Capture, progress: RappTravelProgress)? {
      guard !Task.isCancelled, request.certificate == nil, approval.source.certificate == nil,
        request.fields == approval.fields, let read = permission.openRead(for: approval),
        let progress = RappTravelProgress(
          accepted: read.terminal.accepted, total: read.terminal.total),
        let securityObject = read.document.sodBytes,
        let result = try? project(read.document, for: request)
      else { return nil }
      return (Capture(result: result, securityObject: securityObject), progress)
    }

    private static func payload(
      for request: RappTravelRequest, approval: PhoneTravelPermission.Attempt?
    ) -> TravelDocumentReader.Payload {
      if let image = approval?.payload { return image }
      var selection: TravelDocumentSelection = []
      if request.fields.contains(.portrait) { selection.insert(.portrait) }
      if request.fields.contains(.signature) { selection.insert(.signature) }
      return .requested(
        selection, passport: approval?.passport, storedAccess: approval?.source.registration?.reader
      )
    }

    #if os(iOS)
      internal func acquire(
        _ request: RappTravelRequest,
        source: TravelDocumentReader.ReadSource,
        access: CardAccessNumber,
        leaf: Data?,
        approval: PhoneTravelPermission.Attempt
      ) async throws -> Capture {
        let token = WebEidCancellation()
        if case .nearField = source {
          if let ready = await Self.openPassport(
            request, approval: approval, permission: TravelDisclosure.shared.phone)
          {
            try Task.checkCancellation()
            try await coordinator.reportTravel(ready.progress, operationID: operation)
            return ready.capture
          }
          try await coordinator.reportProgress(operationID: operation, event: .waitingForCard)
        } else {
          await TravelDisclosure.shared.report(0, for: approval)
        }
        return try await withTaskCancellationHandler {
          try await WebEidCancellation.$acquisition.withValue(token) {
            let detected: @Sendable () async throws -> Void = {
              try await coordinator.reportProgress(operationID: operation, event: .cardWaitEnded)
            }
            return try await TravelDocumentReader.$detected.withValue(detected) {
              try await capture(
                request, source: source, access: access, leaf: leaf, approval: approval)
            }
          }
        } onCancel: {
          token.trip()
        }
      }
    #endif

    internal func read(
      _ request: RappTravelRequest,
      source: TravelDocumentReader.ReadSource,
      access: CardAccessNumber,
      leaf: Data?
    ) async throws -> RappTravelResult {
      try await capture(request, source: source, access: access, leaf: leaf, approval: nil).result
    }

    private func capture(
      _ request: RappTravelRequest,
      source: TravelDocumentReader.ReadSource,
      access: CardAccessNumber,
      leaf: Data?,
      approval: PhoneTravelPermission.Attempt?
    ) async throws -> Capture {
      if let expected = request.certificate {
        guard let leaf, RappCertificateFingerprint(certificate: leaf) == expected
        else { throw CancellationError() }
      }
      let (events, sink) = AsyncStream<TravelDocumentProgress>.makeStream(
        bufferingPolicy: .bufferingNewest(1))
      let forwarding = Task {
        var last: Int?
        for await event in events {
          guard last != event.percentage else { continue }
          guard let count = RappTravelProgress(accepted: event.accepted, total: event.total) else {
            throw CancellationError()
          }
          last = event.percentage
          #if os(iOS)
            if let approval {
              await TravelDisclosure.shared.report(event.percentage, for: approval)
            }
          #endif
          try await coordinator.reportTravel(count, operationID: operation)
        }
      }
      defer {
        sink.finish()
        forwarding.cancel()
      }
      let payload = Self.payload(for: request, approval: approval)
      let read = try await TravelDocumentReader.read(
        accessNumber: access,
        target: .init(
          source: source, pairedRoute: approval?.source.route, borrowedFrom: borrowedFrom),
        payload: payload,
        expectedCertificate: request.certificate == nil ? nil : leaf,
        progress: { sink.yield($0) })
      sink.finish()
      try await forwarding.value
      try Task.checkCancellation()
      guard let securityObject = read.document.sodBytes, !securityObject.isEmpty else {
        throw CancellationError()
      }
      if let expected = payload.expectedSecurityObject, expected != securityObject {
        throw CancellationError()
      }
      return try Capture(
        result: Self.project(read.document, for: request), securityObject: securityObject)
    }
  }
#endif
