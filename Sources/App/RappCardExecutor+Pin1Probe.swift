// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import os
  import RappEngine

  extension RappCardExecutor {
    private struct Pin1ProbeState {
      var lockedBeforeStart = false
      var started = false
      var prevented: Refusal?
      var card: RappCertificateFingerprint?
      var probe: RetryProbeOutcome?
      var pristineAllowance: UInt8 = RetryCount.pristineAllowance
    }

    /// Collects the pre-VERIFY PIN 1 probe and authenticated card identity
    /// observed during one browser authentication, while clearing
    /// ``HeldPin1`` immediately on any non-pristine probe or refusal.
    internal final class Pin1ProbeObserver: Sendable {
      private let recorded = OSAllocatedUnfairLock<Pin1ProbeState>(
        initialState: Pin1ProbeState()
      )

      private let deadline: UInt64

      /// Only the last check before transmission may set this reason.
      internal var prevented: Refusal? {
        recorded.withLock { $0.prevented }
      }

      internal var authenticatedCard: RappCertificateFingerprint? {
        recorded.withLock { $0.card }
      }

      internal var preVerifyProbe: RetryProbeOutcome? {
        recorded.withLock { $0.probe }
      }

      internal var pristineAllowance: UInt8 {
        recorded.withLock { $0.pristineAllowance }
      }

      internal init(deadline: UInt64) {
        self.deadline = deadline
      }

      /// A lock can arrive while a different operation occupies the reader.
      internal func phoneLocked() {
        recorded.withLock { state in
          if !state.started { state.lockedBeforeStart = true }
        }
      }

      /// The first credential command owns its answer even if the phone locks.
      internal func beginAuthentication() -> Bool {
        recorded.withLock { state in
          if state.started { return true }
          if RappPlatformClock().monotonicMilliseconds() > deadline {
            state.prevented = .expiredBeforeCredential
            return false
          }
          if state.lockedBeforeStart {
            state.prevented = .lockedBeforeCredential
            return false
          }
          state.started = true
          return true
        }
      }

      internal func recordCard(_ certificateDER: Data) {
        let card = RappCertificateFingerprint(certificate: certificateDER)
        recorded.withLock { $0.card = card }
      }

      internal func recordProbe(_ probe: RetryProbeOutcome) {
        recordProbe(probe, pristineAllowance: RetryCount.pristineAllowance)
      }

      internal func recordProbe(
        _ probe: RetryProbeOutcome,
        pristineAllowance: UInt8
      ) {
        HeldPin1.shared.retain(after: probe, pristineAllowance: pristineAllowance)
        recorded.withLock { state in
          state.pristineAllowance = pristineAllowance
          if state.probe == nil
            || !Pin1Retention.permitsHolding(after: probe, allowance: pristineAllowance)
          {
            state.probe = probe
          }
        }
      }

      internal func clearHeld() {
        HeldPin1.shared.clear()
      }
    }
  }

  extension RappCardExecutor.SignParameters {
    internal var permitsLogin: Bool {
      if qualified { return true }
      guard let approval, HeldPin1.shared.permits(approval) else { return false }
      return pin.isCurrent
    }
  }

  extension RappCardExecutor.SigningPin {
    internal var requiresExistingField: Bool {
      if case .heldPin1 = self { return true }
      return false
    }

    /// A queued approval is valid only on its original physical card.
    internal var isCurrent: Bool {
      guard case .heldPin1(let lease) = self else { return true }
      return HeldPin1.shared.entry(for: lease) != nil
    }

    internal func matches(_ card: RappCertificateFingerprint) -> Bool {
      guard case .heldPin1(let lease) = self else { return true }
      return lease.scope.card == card
    }
  }
#endif
