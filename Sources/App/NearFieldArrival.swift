// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A slot event wakes the waiter immediately.
///
/// The timer covers missing notifications and dismissal of the system sheet.
internal struct NearFieldArrival: Sendable {
  internal enum State: Sendable {
    case waiting
    case detected
    case dismissed
  }

  private static let timeoutSeconds = 20
  private static let timeout: Duration = .seconds(Self.timeoutSeconds)
  private static let fallback: Duration = .milliseconds(100)
  private let pollInterval: Duration
  private let wake = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

  internal init() {
    self.init(pollInterval: Self.fallback)
  }

  internal init(pollInterval: Duration) {
    self.pollInterval = pollInterval
  }

  internal func signal() {
    wake.continuation.yield()
  }

  /// One waiter per slot request.
  ///
  /// Bursts coalesce without using up the timeout.
  internal func wait(
    inspect: () -> State
  ) async -> State {
    let deadline = ContinuousClock.now.advanced(by: Self.timeout)
    let poll = Task {
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: pollInterval)
        } catch {
          return
        }
        signal()
      }
    }
    defer {
      poll.cancel()
      wake.continuation.finish()
    }
    signal()
    for await _ in wake.stream {
      guard !Task.isCancelled else { return .dismissed }
      let state = inspect()
      if state != .waiting || ContinuousClock.now >= deadline { return state }
    }
    return .dismissed
  }
}
