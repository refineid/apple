// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// Binds a UI request to the insertion visible before the first suspension.
///
/// A batch, including each separate document, inherits the same binding.
@MainActor
internal struct CardRequest {
  internal static var acceptsResult: Bool {
    #if os(macOS)
      current?.isCurrent ?? true
    #else
      true
    #endif
  }

  #if os(macOS)
    @TaskLocal internal static var current: Self?
    internal let local = CardSelection.shared.local
    internal let target = CardSelection.shared.target
    internal let document = CardSelection.shared.requestDocument
    internal let retries = CardSelection.shared.retries

    internal var isCurrent: Bool {
      let selection = CardSelection.shared
      return local === selection.local && target == selection.target
        && document == selection.requestDocument && retries === selection.retries
    }
  #endif

  internal static func invalidateReading() {
    #if os(macOS)
      if let source = current?.retries {
        CredentialRetryHealth.shared.invalidate(source)
      }
    #endif
  }

  /// An absent or stale snapshot cannot confirm the old retry count.
  internal static func acceptsMutation(_ snapshot: CardMaintenance.Snapshot?) -> Bool {
    #if os(macOS)
      if let source = current?.retries, snapshot == nil || !acceptsResult {
        CredentialRetryHealth.shared.invalidate(source)
      }
    #endif
    return acceptsResult
  }

  internal static func publish(_ report: CredentialProbeReport?) {
    #if os(macOS)
      if let source = current?.retries, !DemoMode.shared.isActive, acceptsResult {
        CredentialRetryHealth.shared.receive(report, from: source)
      }
    #else
      CredentialRetryHealth.shared.update(report)
    #endif
  }

  internal static func reportInitialPin2() {
    #if os(macOS)
      guard let current, let source = current.retries, !DemoMode.shared.isActive else { return }
      guard current.isCurrent else {
        CredentialRetryHealth.shared.invalidate(source)
        return
      }
      CredentialRetryHealth.shared.markChange(from: source)
    #else
      CredentialRetryHealth.shared.markPin2RequiresChangeBeforeSigning()
    #endif
  }

  internal func start(_ operation: @escaping @MainActor () async -> Void) {
    Task {
      #if os(macOS)
        await Self.$current.withValue(self) { await operation() }
      #else
        await operation()
      #endif
    }
  }
}
