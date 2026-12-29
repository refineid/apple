// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Admits image-bearing frames on one recognizer's serial queue.
internal struct CardScanSchedule {
  private enum State {
    case ready
    case waiting(until: ContinuousClock.Instant)
    case finished
  }

  /// Space Vision starts to leave time for the preview.
  ///
  /// A slow pass already uses this budget, so it needs no extra delay afterward.
  private static let minimumSpacingMilliseconds = 150

  private var state = State.ready

  /// A skipped frame never postpones the next attempt.
  internal mutating func begin(at now: ContinuousClock.Instant) -> Bool {
    switch state {
    case .finished:
      return false

    case .waiting(let deadline) where now < deadline:
      return false

    case .ready, .waiting:
      state = .waiting(until: now.advanced(by: .milliseconds(Self.minimumSpacingMilliseconds)))
      return true
    }
  }

  /// Stop scanning before delivering the first supported QR result.
  internal mutating func finish() {
    state = .finished
  }
}
