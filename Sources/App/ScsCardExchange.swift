// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_SCS
  import CardCore
  import Foundation
  import os

  /// One local selection and cancellation lifetime for the whole HTTP exchange.
  internal final class ScsCardExchange: Sendable {
    @TaskLocal internal static var current: ScsCardExchange?
    internal let card: CardRequest
    internal let cancellation: ScsPromptCancellationToken
    private let attempted = OSAllocatedUnfairLock(initialState: false)

    @MainActor internal var binding: ScsDocumentBinding? {
      cancellation.isCancelled ? nil : card.scsBinding
    }

    /// The synchronous SCS dispatcher and card worker run off the main queue.
    internal var liveBinding: ScsDocumentBinding? {
      DispatchQueue.main.sync { MainActor.assumeIsolated { binding } }
    }

    internal init(card: CardRequest, cancellation: ScsPromptCancellationToken) {
      self.card = card
      self.cancellation = cancellation
    }

    internal func beginVerification() -> Bool {
      DispatchQueue.main.sync {
        MainActor.assumeIsolated {
          guard binding != nil else { return false }
          attempted.withLock { $0 = true }
          return true
        }
      }
    }

    /// Forget the original insertion's counters even if the holder moved on.
    @MainActor
    internal func finish() {
      if !card.isCurrent { cancellation.cancel() }
      guard attempted.withLock({ $0 }), let owner = card.retries else { return }
      let health = CredentialRetryHealth.shared
      health.invalidate(owner)
      health.reprobeIfSelected(owner)
    }
  }
#endif
