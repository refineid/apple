// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reports when a state has lasted past a limit.
///
/// A card mints its identity in well under a second; one that stays
/// without an identity much longer is worth a warning, and only then.
@MainActor
internal final class SettleDeadline {
  // MARK: Properties

  internal private(set) var hasExpired = false

  private let limit: Duration
  private let recoveryDelay: Duration?
  private let onRecover: (@MainActor () async -> Void)?
  private let onChange: @MainActor (Bool) -> Void
  private var pending: Task<Void, Never>?
  private var pendingRecovery: Task<Void, Never>?

  // MARK: Lifecycle

  internal convenience init(
    limit: Duration,
    onChange: @escaping @MainActor (Bool) -> Void
  ) {
    self.init(
      limit: limit,
      recoveryDelay: nil,
      onRecover: nil,
      onChange: onChange
    )
  }

  internal init(
    limit: Duration,
    recoveryDelay: Duration?,
    onRecover: (@MainActor () async -> Void)?,
    onChange: @escaping @MainActor (Bool) -> Void
  ) {
    self.limit = limit
    self.recoveryDelay = recoveryDelay
    self.onRecover = onRecover
    self.onChange = onChange
  }

  // MARK: Functions

  /// Records whether a card is present without an identity now.
  internal func cardWithoutIdentity(_ waiting: Bool) {
    pending?.cancel()
    pending = nil
    pendingRecovery?.cancel()
    pendingRecovery = nil
    guard waiting else {
      set(false)
      return
    }
    if let recoveryDelay, let onRecover, recoveryDelay < limit {
      pendingRecovery = Task { @MainActor in
        try? await Task.sleep(for: recoveryDelay)
        guard !Task.isCancelled else { return }
        await onRecover()
      }
    }
    let delay = limit
    pending = Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self?.pendingRecovery?.cancel()
      self?.set(true)
    }
  }

  private func set(_ expired: Bool) {
    guard hasExpired != expired else { return }
    hasExpired = expired
    onChange(expired)
  }
}
