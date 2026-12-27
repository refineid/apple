// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappPersistentRequesterClient {
    internal typealias Presence = AsyncThrowingStream<
      RappHeldRequesterSession.CardBinding, any Error
    >

    /// Capture the first presence on the transport queue.
    ///
    /// A later retap may
    /// confirm a new request but cannot revive this one.
    internal func exchange(
      _ operation: RappRequesterOperation, until deadline: Date
    ) async throws -> RappRequesterResponse {
      guard let pair = try? await resolvedPair() else {
        throw RappRequesterClientError.noActivePair
      }
      let pairID = pair.metadata().pairId
      let (presence, continuation) = Presence.makeStream(bufferingPolicy: .bufferingOldest(1))
      let session = RappHeldRequesterSession(pair: pair, policy: policy) { [weak self] report in
        self?.receive(report, pairID: pairID, presence: continuation)
      }
      let installed = state.withLock { held -> Bool in
        guard held.outcome == nil, !Task.isCancelled else { return false }
        held.session = session
        return true
      }
      guard installed else { throw RappRequesterClientError.timedOut }
      defer { continuation.finish() }
      session.start()
      var iterator = presence.makeAsyncIterator()
      guard let binding = try await iterator.next(),
        accepts(binding), session.cardBinding == binding
      else { throw RappRequesterClientError.protocolFailure }
      return try await session.performBound(operation, for: binding, until: deadline) {
        self.state.withLock { $0.outcome == nil } && self.isSelected(operation)
      }
    }

    internal func accepts(_ binding: RappHeldRequesterSession.CardBinding) -> Bool {
      guard let authentication else { return explicitPairing == nil }
      return binding.confirms(authentication, at: Date())
    }

    private func receive(
      _ report: RappHeldRequesterSession.Report, pairID: Data, presence: Presence.Continuation
    ) {
      switch report {
      case .cardStatus:
        let current = state.withLock { $0.session }?.cardBinding
        guard state.withLock({ $0.observe(current) }), current.map(accepts) != false else {
          settle(.failure(.protocolFailure))
          presence.finish(throwing: RappRequesterClientError.protocolFailure)
          return
        }
        if let current { presence.yield(current) }
      case .peerNamed(let name):
        RappPeerName.record(name, pairID: pairID, in: vault)
      case .closed(let reason):
        if reason.serviceWithdrawn {
          RappRequesterNotices.post(RappRequesterNotices.serviceWithdrawn)
        }
        if reason.peerRevokedPairing {
          try? RappPairRevocation.revoke(pairID: pairID, in: vault, clock: RappPlatformClock())
          RappRequesterNotices.post(RappRequesterNotices.pairingRevoked)
        }
        let connected = state.withLock { $0.session }?.state.withLock { $0.connected } == true
        presence.finish(
          throwing: connected
            ? RappRequesterClientError.transport : RappRequesterClientError.peerNotFound)
      case .established, .localNetworkDenied, .bluetoothPeer, .bluetoothTrace:
        break
      }
    }
  }
#endif
