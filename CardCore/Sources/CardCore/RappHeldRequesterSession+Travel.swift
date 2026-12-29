// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappHeldRequesterSession {
    /// One uninterrupted offer on a session, independent of the other travel capability.
    public struct TravelBinding: Equatable, Sendable {
      fileprivate let certificate: RappCertificateFingerprint?
      private let generation = UUID()

      fileprivate init(_ certificate: RappCertificateFingerprint?) {
        self.certificate = certificate
      }
    }

    internal struct TravelOffers: Sendable {
      private var standalone: TravelBinding?
      private var bound: TravelBinding?

      internal mutating func observe(_ status: RappCardStatus) {
        standalone = status.travel ? standalone ?? TravelBinding(nil) : nil
        guard status.cardTravel, case .present(let leaf) = status.card else {
          bound = nil
          return
        }
        if bound?.certificate != leaf { bound = TravelBinding(leaf) }
      }

      internal func binding(for certificate: RappCertificateFingerprint?) -> TravelBinding? {
        guard let certificate else { return standalone }
        return bound?.certificate == certificate ? bound : nil
      }
    }

    /// A nil certificate selects only the standalone scanner.
    public func travelBinding(for certificate: RappCertificateFingerprint?) -> TravelBinding? {
      guard pair.grantsCardStatus else { return nil }
      return state.withLock { held in
        held.established && !held.finished ? held.travelOffers.binding(for: certificate) : nil
      }
    }

    /// Admit a user gesture only on an idle session.
    ///
    /// Never queue a disclosure
    /// behind a login or transfer an earlier consent to a new scanner.
    @preconcurrency
    public func performTravel(
      _ request: RappTravelRequest,
      for selection: TravelBinding,
      progress: @escaping @Sendable (RappTravelProgress) -> Void,
      isolation: isolated (any Actor)? = #isolation,
      isSelected: () -> Bool
    ) async throws -> RappTravelResult {
      try Task.checkCancellation()
      let acquired = state.withLock { held in
        guard held.established, !held.finished, !held.operating,
          held.travelOffers.binding(for: request.certificate) == selection
        else { return false }
        held.operating = true
        held.travelProgress = progress
        return true
      }
      guard acquired else { throw OperationError.notEstablished }
      defer {
        state.withLock { $0.travelProgress = nil }
        releaseTurn()
      }
      let response = try await withTaskCancellationHandler {
        try await performOnTurn(
          .readTravel(request), lifetime: policy.maximumOperationLifetimeMilliseconds,
          binding: nil, isolation: isolation
        ) {
          travelBinding(for: request.certificate) == selection && isSelected()
        }
      } onCancel: {
        self.finish(.localRequest)
      }
      try Task.checkCancellation()
      guard travelBinding(for: request.certificate) == selection, isSelected(),
        case .travel(let result) = response
      else {
        throw OperationError.closed
      }
      return result
    }
  }
#endif
