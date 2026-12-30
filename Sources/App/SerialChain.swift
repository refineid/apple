// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import os

/// Runs bodies one after another in the order they arrive, and lets a
/// body that calls back into the chain proceed instead of waiting for
/// itself.
///
/// A card session holder puts every use of its channel through one
/// chain, so two operations, or a preparation and an operation, never
/// touch the channel at once. A call made from inside a running body
/// (a session failure closing the holder, the holder yielding to the
/// app's own card work it triggered) is re-entrant and runs at once:
/// queuing it behind the body it came from would wait forever.
internal actor SerialChain {
  /// Shared with the session worker until the first card command.
  internal struct Handoff: Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    internal var isCancelled: Bool { cancelled.withLock { $0 } }

    fileprivate func cancel() {
      cancelled.withLock { $0 = true }
    }
  }

  /// A call from another holder still has to wait on this queue.
  @TaskLocal private static var current: SerialChain?

  /// The last body queued; the next one runs after it.
  private var tail: Task<Void, Never>?

  /// Keep release and the next reader session on one turn.
  ///
  /// The queue runs in its own task, so remember a cancellation while
  /// waiting for the slot.
  internal func withHandoff<Value: Sendable>(
    releasing release: @escaping @Sendable () async -> Void,
    perform operation: @escaping @Sendable (Handoff) async -> Value?
  ) async -> Value? {
    let handoff = Handoff()
    return await withTaskCancellationHandler {
      await run { () async -> Value? in
        guard !handoff.isCancelled else { return nil }
        await release()
        guard !handoff.isCancelled else { return nil }
        return await operation(handoff)
      }
    } onCancel: {
      handoff.cancel()
    }
  }

  /// Runs `body` after every body queued before it, or at once when the
  /// caller is itself a chained body.
  internal func run<Value: Sendable>(
    _ body: @escaping @Sendable () async -> Value
  ) async -> Value {
    if Self.current === self {
      return await body()
    }
    let previous = tail
    let task = Task { () -> Value in
      await previous?.value
      return await Self.$current.withValue(self) {
        await body()
      }
    }
    tail = Task { _ = await task.value }
    return await task.value
  }
}
