// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import CryptoKit
  import Foundation
  import os
  import RappEngine
  import Security

  /// One per connection and endpoint.
  ///
  /// Only a verified begin can install
  /// context.
  ///
  /// Checking an execute consumes the slot even when it fails.
  internal final class ScsAgreementSlot: Sendable {
    internal struct Pending: Sendable {
      internal let identifier: RappOperationIdentifier
      internal let epoch: UUID
      internal let origin: String
      internal let authentication: RappCertificateFingerprint
      internal let certificate: RappCertificateFingerprint
      internal let evidence: ScsAgreementEvidence
      internal let deadline: UInt64

      internal init(
        identifier: RappOperationIdentifier,
        epoch: UUID,
        binding: RappScsBinding,
        evidence: ScsAgreementEvidence,
        deadline: UInt64
      ) {
        self.identifier = identifier
        self.epoch = epoch
        self.origin = binding.origin
        self.authentication = binding.authenticationFingerprint
        self.certificate = binding.certificateFingerprint
        self.evidence = evidence
        self.deadline = deadline
      }
    }

    private struct State: Sendable {
      var turn: UUID?
      var pending: Pending?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    internal func start(_ turn: UUID) throws -> Pending? {
      try state.withLock { state in
        guard state.turn == nil else { throw ScsRemoteSignature.refused }
        state.turn = turn
        defer { state.pending = nil }
        return state.pending
      }
    }

    internal func finish(_ turn: UUID, pending: Pending?) throws {
      try state.withLock { state in
        guard state.turn == turn else { throw ScsRemoteSignature.refused }
        state.turn = nil
        state.pending = pending
      }
      guard let pending else { return }
      let now = ScsRemoteSignature.now
      let delay = pending.deadline > now ? pending.deadline - now : 0
      let identifier = pending.identifier
      Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(delay))
        self?.state.withLock { state in
          if state.pending?.identifier == identifier { state.pending = nil }
        }
      }
    }

    internal func clear() {
      state.withLock { $0 = State() }
    }
  }
#endif
