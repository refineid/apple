// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// Binds a UI request to the insertion visible before the first suspension.
///
/// A batch, including each separate document, inherits the same binding.
@MainActor
internal struct CardRequest {
  internal enum Maintenance {
    case activate
    case managePins
  }

  internal static var acceptsResult: Bool {
    #if os(macOS)
      current?.isCurrent ?? true
    #else
      true
    #endif
  }

  #if os(macOS)
    @TaskLocal internal static var current: Self?
    private let selection: CardSelection
    private let target: ReaderTarget
    private let binding: DocumentRegistry.LocalBinding?

    internal var retries: LocalRetryState? { binding?.retries }

    internal var local: LocalCardRecovery? {
      guard case .recovered(let recovery) = binding else { return nil }
      return recovery
    }

    internal var isCurrent: Bool {
      target == selection.target && binding == selection.binding
    }

    internal init() {
      self.init(selection: .shared)
    }

    internal init(selection: CardSelection) {
      self.selection = selection
      target = selection.target
      binding = selection.binding
    }
  #endif

  internal static func permitsMaintenance(_ action: Maintenance) -> Bool {
    #if os(macOS)
      DemoMode.shared.isActive || current?.permits(action) == true
    #else
      true
    #endif
  }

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

  #if os(macOS)
    internal func permits(_ action: Maintenance) -> Bool {
      guard isCurrent, let binding else { return false }
      switch (binding, action) {
      case (.activation, .activate), (.published, .managePins), (.recovered, .managePins):
        return true

      default:
        return false
      }
    }

    internal func candidate(in registry: DocumentRegistry) -> CardMaintenance.UncheckedCard? {
      guard target == selection.target, let binding else { return nil }
      return registry.candidate(for: binding, selection: selection)
    }
  #endif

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
