// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import Foundation

  internal final class WebEidCancellation: @unchecked Sendable {
    /// The specific card acquisition on this task, including its serial chain.
    @TaskLocal internal static var acquisition: WebEidCancellation?

    private let lock = NSLock()
    private var cancelled = false

    internal var isCancelled: Bool {
      lock.lock()
      defer { lock.unlock() }
      return cancelled
    }

    internal func trip() {
      lock.lock()
      cancelled = true
      lock.unlock()
    }
  }

#endif
