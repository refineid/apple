// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappHeldRequesterSession {
    /// An uninterrupted scanner offer.
    ///
    /// A passport needs no login identity.
    public struct TravelBinding: Equatable, Sendable {
      /// Status observed on this session, including reader and card changes.
      public let status: RappCardStatus
      /// A local presentation key, never sent to the phone.
      public let generation = UUID()

      internal static func observing(_ status: RappCardStatus, after prior: Self?) -> Self? {
        guard status.travel else { return nil }
        return prior?.status == status ? prior : Self(status: status)
      }

      internal func permits(_ request: RappTravelRequest) -> Bool {
        guard let certificate = request.certificate else { return true }
        return status.card == .present(certificate)
      }
    }

    /// The current scanner generation, independent of certificate publication.
    public var travelBinding: TravelBinding? {
      state.withLock { $0.established && !$0.finished ? $0.travelBinding : nil }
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
          held.travelBinding == selection, selection.permits(request)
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
          travelBinding == selection && isSelected()
        }
      } onCancel: {
        self.finish(.localRequest)
      }
      try Task.checkCancellation()
      guard travelBinding == selection, isSelected(), case .travel(let result) = response else {
        throw OperationError.closed
      }
      return result
    }
  }
#endif
