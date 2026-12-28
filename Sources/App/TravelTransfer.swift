// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// Local chip data is projected onto the approved fields before entering RAPP.
  internal struct TravelTransfer {
    internal let coordinator: RappConnectionCoordinator
    internal let operation: RappOperationIdentifier

    internal static func project(_ document: TravelDocumentData, for request: RappTravelRequest)
      throws
      -> RappTravelResult
    {
      let fields = request.fields
      guard let integrity = document.sodIntegrity, integrity.allMatched,
        integrity.matchedGroups.contains(.dg1), let mrz = document.parsedMrz
      else { throw CancellationError() }
      let name = [mrz.givenNames, mrz.surname].filter { !$0.isEmpty }.joined(separator: " ")
      let portrait =
        fields.contains(.portrait)
        ? try checkedImage(document.faceImage, group: .dg2, integrity: integrity) : nil
      let signature =
        fields.contains(.signature) && document.dataGroups.contains(.dg7)
        ? try checkedImage(document.signatureImage, group: .dg7, integrity: integrity) : nil
      guard
        let result = RappTravelResult(
          request: request, portrait: portrait, signature: signature,
          holderName: fields.contains(.holderName) ? name : nil,
          documentNumber: fields.contains(.documentNumber) ? mrz.documentNumber : nil)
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

    #if os(iOS)
      internal func acquire(
        _ request: RappTravelRequest,
        source: TravelDocumentReader.ReadSource,
        access: CardAccessNumber,
        leaf: Data?
      ) async throws -> RappTravelResult {
        let token = WebEidCancellation()
        if case .nearField = source {
          try await coordinator.reportProgress(operationID: operation, event: .waitingForCard)
        }
        return try await withTaskCancellationHandler {
          try await WebEidCancellation.$acquisition.withValue(token) {
            let detected: @Sendable () async throws -> Void = {
              try await coordinator.reportProgress(operationID: operation, event: .cardWaitEnded)
            }
            return try await TravelDocumentReader.$detected.withValue(detected) {
              try await read(request, source: source, access: access, leaf: leaf)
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
      if let expected = request.certificate {
        guard let leaf, RappCertificateFingerprint(certificate: leaf) == expected
        else { throw CancellationError() }
      }
      var selection: TravelDocumentSelection = []
      if request.fields.contains(.portrait) { selection.insert(.portrait) }
      if request.fields.contains(.signature) { selection.insert(.signature) }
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
          try await coordinator.reportTravel(count, operationID: operation)
        }
      }
      defer {
        sink.finish()
        forwarding.cancel()
      }
      let read = try await TravelDocumentReader.read(
        accessNumber: access, source: source, selection: selection,
        expectedCertificate: request.certificate == nil ? nil : leaf,
        progress: { sink.yield($0) })
      sink.finish()
      try await forwarding.value
      try Task.checkCancellation()
      return try Self.project(read.document, for: request)
    }
  }
#endif
