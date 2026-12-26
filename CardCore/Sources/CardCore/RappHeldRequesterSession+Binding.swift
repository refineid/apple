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

      /// A token publication is usable only for this live authentication leaf.
      public func confirms(_ authentication: CertBundle, at date: Date) -> Bool {
        authentication.role == .authentication && authentication.isCurrent(at: date)
          && RappCertificateFingerprint(certificate: authentication.leafDER) == fingerprint
      }
    }

    /// Absence ends the binding even if the same card returns during grace.
    public var cardBinding: CardBinding? {
      state.withLock { $0.established && !$0.finished ? $0.cardBinding : nil }
    }

    /// A withdrawal ends only the signing generation, even for the same card.
    public var signingBinding: CardBinding? {
      state.withLock { $0.established && !$0.finished ? $0.signingBinding : nil }
    }

    private func currentBinding(for operation: RappRequesterOperation) -> CardBinding? {
      operation.requiresSigningAvailability ? signingBinding : cardBinding
    }

    /// Queue TLS handoffs in arrival order and admit interactive requests only when idle.
    public func performBound(
      _ operation: RappRequesterOperation,
      for binding: CardBinding,
      until deadline: Date,
      isolation: isolated (any Actor)? = #isolation,
      isSelected: () -> Bool
    ) async throws -> RappRequesterResponse {
      try Task.checkCancellation()
      if case .browserAuthentication = operation {
        try await takeTurn(until: deadline)
      } else {
        let acquired = state.withLock { held in
          guard !held.finished, held.established, held.binding(for: operation) == binding,
            !held.operating
          else { return false }
          held.operating = true
          return true
        }
        guard acquired else { throw OperationError.notEstablished }
      }
      defer { releaseTurn() }
      try Task.checkCancellation()
      guard currentBinding(for: operation) == binding else { throw OperationError.closed }
      let millisecondsPerSecond = 1_000.0
      let remaining = deadline.timeIntervalSinceNow * millisecondsPerSecond
      guard remaining >= 1 else { throw OperationError.terminal(.operationExpired) }
      let limit = policy.maximumOperationLifetimeMilliseconds
      let lifetime = remaining < Double(limit) ? UInt64(remaining) : limit
      let response = try await withTaskCancellationHandler {
        try await performOnTurn(
          operation, lifetime: lifetime, binding: binding, isolation: isolation,
          isSelected: isSelected)
      } onCancel: {
        self.finish(.localRequest)
      }
      try Task.checkCancellation()
      guard currentBinding(for: operation) == binding, isSelected(), Date() < deadline else {
        throw OperationError.closed
      }
      return response
    }
  }
#endif
