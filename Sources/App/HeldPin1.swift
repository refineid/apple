// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import os
  import RappEngine

  /// One phone-side PIN 1 for a pairing and an uninterrupted card presence.
  ///
  /// The registered certificate identifies the card but cannot prove presence.
  /// Only a live field or the same reader insertion can authorize a lease.
  internal final class HeldPin1: Sendable {
    internal struct Scope: Equatable, Sendable {
      internal let pairID: Data
      internal let card: RappCertificateFingerprint
      internal let route: CardSessionRoute
    }

    /// One approved login with its original continuous card presence.
    internal struct Login: Sendable {
      internal let pairID: Data
      internal let route: CardSessionRoute
      internal let epoch: UInt64
      internal let deadline: UInt64
      internal var resuming = false
    }

    /// An approval carries no credential while it waits for the card worker.
    internal struct Lease: Sendable {
      internal let scope: Scope
      internal let epoch: UInt64
    }

    private struct State {
      var field: UUID?
      var epoch: UInt64 = 0
      var scope: Scope?
      var revoked: Set<Data> = []
      var held = CardBoundPin1<RappCertificateFingerprint>()

      mutating func clear() {
        held.clear()
        scope = nil
        epoch &+= 1
      }

      func permits(_ scope: Scope) -> Bool {
        guard !scope.pairID.isEmpty, !revoked.contains(scope.pairID) else { return false }
        switch scope.route {
        case .reader:
          return true
        case .antenna:
          return field != nil
        case .unavailable:
          return false
        }
      }
    }

    internal static let shared = HeldPin1()
    private let state = OSAllocatedUnfairLock(initialState: State())

    internal var epoch: UInt64 { state.withLock { $0.epoch } }

    /// Opening a replacement field never revives a previous approval.
    internal func openedField(_ identifier: UUID) {
      state.withLock { state in
        if state.field != nil || state.scope != nil { state.clear() }
        state.field = identifier
      }
    }

    internal func lostField(_ identifier: UUID) {
      state.withLock { state in
        guard state.field == identifier else { return }
        state.field = nil
        state.clear()
      }
    }

    internal func lease(for scope: Scope) -> Lease? {
      state.withLock { state in
        guard state.scope == scope, state.permits(scope) else { return nil }
        return Lease(scope: scope, epoch: state.epoch)
      }
    }

    internal func entry(for lease: Lease) -> Pin1Entry? {
      state.withLock { state in
        guard state.epoch == lease.epoch, state.scope == lease.scope,
          state.permits(lease.scope)
        else { return nil }
        return state.held.current(card: lease.scope.card)
      }
    }

    internal func keep(onlyFor card: RappCertificateFingerprint?) {
      state.withLock { state in
        guard let card, state.scope?.card == card else {
          state.clear()
          return
        }
      }
    }

    internal func retain(after probe: RetryProbeOutcome, pristineAllowance: UInt8) {
      if !Pin1Retention.permitsHolding(after: probe, allowance: pristineAllowance) { clear() }
    }

    internal func accepts(pairID: Data) -> Bool {
      state.withLock { !pairID.isEmpty && !$0.revoked.contains(pairID) }
    }

    /// Check new entries as well as held PINs immediately before transmission.
    internal func permits(_ login: Login) -> Bool {
      state.withLock { state in
        guard !login.pairID.isEmpty, !state.revoked.contains(login.pairID),
          login.route != .unavailable
        else { return false }
        guard login.resuming else { return true }
        return login.epoch == state.epoch && (login.route.usesReader || state.field != nil)
      }
    }

    /// Revocation also invalidates a first login awaiting its card response.
    internal func revoke(pairID: Data) {
      state.withLock { state in
        state.revoked.insert(pairID)
        if state.scope?.pairID == pairID { state.clear() }
      }
    }

    /// A late cancellation can only affect the hold that started this work.
    internal func cancel(pairID: Data, startingEpoch: UInt64) {
      state.withLock { state in
        guard state.epoch == startingEpoch, state.scope?.pairID == pairID else { return }
        state.clear()
      }
    }

    /// A loss or refusal while the card was working invalidates even a late success.
    ///
    /// The result says whether this exact hold is still authorized at settlement.
    @discardableResult
    internal func settle(
      _ result: CardBoundPin1<RappCertificateFingerprint>.Settlement,
      for scope: Scope?,
      startingEpoch: UInt64
    ) -> Bool {
      state.withLock { state in
        guard startingEpoch == state.epoch, let scope, state.permits(scope) else { return false }
        switch result {
        case .accepted(let entry, let probe, let card, let allowance):
          state.clear()
          guard card == scope.card,
            Pin1Retention.permitsHolding(after: probe, allowance: allowance)
          else { return false }
          state.held.hold(entry, card: scope.card)
          state.scope = scope
        case .probed(let probe, let allowance):
          if !Pin1Retention.permitsHolding(after: probe, allowance: allowance) {
            state.clear()
          }
        case .clear, .cardUnavailable:
          state.clear()
        case .unchanged:
          break
        }
        return state.scope == scope
      }
    }

    internal func clear() {
      state.withLock { $0.clear() }
    }
  }
#endif
