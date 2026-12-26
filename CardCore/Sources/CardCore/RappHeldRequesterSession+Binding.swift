// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappHeldRequesterSession {
    /// A continuous confirmation of one leaf on one authenticated session.
    public struct CardBinding: Equatable, Sendable {
      /// The authentication leaf the phone reports for this card.
      public let fingerprint: RappCertificateFingerprint
      private let generation = UUID()

      private init(_ fingerprint: RappCertificateFingerprint) {
        self.fingerprint = fingerprint
      }

      internal static func observing(_ status: RappCardPresence, after prior: Self?) -> Self? {
        guard case .present(let fingerprint) = status else { return nil }
        return prior?.fingerprint == fingerprint ? prior : Self(fingerprint)
      }
    }

    /// Absence ends the binding even if the same card returns during grace.
    public var cardBinding: CardBinding? {
      state.withLock { $0.established && !$0.finished ? $0.cardBinding : nil }
    }

    /// Do not queue an interactive request behind a different operation.
    public func performBound(
      _ operation: RappRequesterOperation, for binding: CardBinding, until deadline: Date
    ) async throws -> RappRequesterResponse {
      try Task.checkCancellation()
      let acquired = state.withLock { held in
        guard !held.finished, held.established, held.cardBinding == binding,
          !held.operating
        else { return false }
        held.operating = true
        return true
      }
      guard acquired else { throw OperationError.notEstablished }
      defer { releaseTurn() }
      let millisecondsPerSecond = 1_000.0
      let remaining = deadline.timeIntervalSinceNow * millisecondsPerSecond
      guard remaining >= 1 else { throw OperationError.terminal(.operationExpired) }
      let limit = policy.maximumOperationLifetimeMilliseconds
      let lifetime = remaining < Double(limit) ? UInt64(remaining) : limit
      let response = try await withTaskCancellationHandler {
        try await performOnTurn(operation, lifetime: lifetime, binding: binding)
      } onCancel: {
        self.close()
      }
      try Task.checkCancellation()
      guard cardBinding == binding, Date() < deadline else { throw OperationError.closed }
      return response
    }
  }
#endif
