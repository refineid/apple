// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Dispatch
import os

/// Only the visible scanner may start capture or deliver a recognition.
@MainActor
internal final class CardScanLifecycle {
  /// Identity separates callbacks from successive appearances of one controller.
  internal final class Appearance: Sendable {
    private let active: OSAllocatedUnfairLock<Bool>

    internal var isActive: Bool {
      active.withLock { $0 }
    }

    fileprivate init() {
      active = OSAllocatedUnfairLock(initialState: true)
    }

    /// Check at execution time because a stop may still be ahead of us.
    internal func enqueue(on queue: DispatchQueue, _ command: @escaping @Sendable () -> Void) {
      queue.async { [self] in
        guard isActive else { return }
        command()
      }
    }

    fileprivate func invalidate() {
      active.withLock { $0 = false }
    }
  }

  private enum State {
    case hidden
    case requesting(Appearance)
    case capturing(Appearance)
    case finished
  }

  private var state = State.hidden

  internal var capture: Appearance? {
    guard case .capturing(let current) = state else { return nil }
    return current
  }

  internal func appear() -> Appearance? {
    guard case .hidden = state else { return nil }
    let appearance = Appearance()
    state = .requesting(appearance)
    return appearance
  }

  internal func isRequesting(_ appearance: Appearance) -> Bool {
    guard case .requesting(let current) = state else { return false }
    return current === appearance
  }

  /// Check ownership after the permission prompt, before touching the camera.
  internal func beginCapture(
    for appearance: Appearance, authorized: Bool, configure: () -> Bool
  ) -> Bool {
    guard isRequesting(appearance) else { return false }
    guard authorized, configure() else {
      appearance.invalidate()
      state = .hidden
      return false
    }
    state = .capturing(appearance)
    return true
  }

  /// Claim one result before handing control to the setup flow.
  internal func acceptResult(from appearance: Appearance) -> Bool {
    guard capture === appearance else { return false }
    return dismiss()
  }

  /// An interrupted appearance may resume with a new recognizer.
  internal func disappear() -> Bool {
    if case .finished = state { return false }
    return endAppearance(next: .hidden)
  }

  /// Dismantling and accepted results permanently close the scanner.
  internal func dismiss() -> Bool {
    endAppearance(next: .finished)
  }

  /// Return whether a capture was started and needs a matching stop.
  private func endAppearance(next: State) -> Bool {
    let running = capture != nil
    switch state {
    case .requesting(let appearance), .capturing(let appearance):
      appearance.invalidate()
    case .hidden, .finished:
      break
    }
    state = next
    return running
  }
}
