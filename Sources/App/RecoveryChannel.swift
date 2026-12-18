// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import CardCore
  import Foundation
  import os

  /// Carries cancellation from the deadline task to synchronous card work.
  ///
  /// The exclusive session may finish opening after the token appears.
  /// Every command checks cancellation, including activation preflight.
  internal struct RecoveryChannel<Base: CardChannel & Sendable>: CardChannel, Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let base: Base

    internal var readChunkLength: ReadChunkLength { base.readChunkLength }

    internal var isCancelled: Bool { cancelled.withLock { $0 } }

    internal init(_ base: Base) {
      self.base = base
    }

    internal func cancel() {
      cancelled.withLock { $0 = true }
    }

    internal func transmit(_ payload: Data) throws -> Data {
      guard !isCancelled else { throw CancellationError() }
      return try base.transmit(payload)
    }
  }
#endif
