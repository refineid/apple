// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Binds a UI request to the insertion visible before the first suspension.
///
/// A batch, including each separate document, inherits the same binding.
@MainActor
internal struct CardRequest {
  internal static var acceptsResult: Bool {
    current?.isCurrent ?? true
  }

  @TaskLocal internal static var current: Self?
  private let demo: DemoMode
  private let sourceID: UUID
  private let virtual: Bool

  #if os(macOS)
    private let selection: CardSelection
    private let revision: UUID
    private let target: ReaderTarget
    private let binding: DocumentRegistry.LocalBinding?

    internal var retries: LocalRetryState? { binding?.retries }

    #if FEATURE_SCS
      internal var scsBinding: ScsDocumentBinding? {
        guard isCurrent, !virtual, retries != nil else { return nil }
        return ScsDocumentBinding(selection: revision, source: sourceID)
      }
    #endif

    internal var local: LocalCardRecovery? {
      guard case .recovered(let recovery) = binding else { return nil }
      return recovery
    }
  #else
    private let usesReader: Bool
    private let reader: DocumentRegistry.SoleReader?
  #endif

  internal var isCurrent: Bool {
    guard sourceID == demo.sourceID, virtual == demo.isActive else { return false }
    #if os(macOS)
      return virtual
        || (revision == selection.revision && target == selection.target
          && binding == selection.binding)
    #else
      return virtual || !usesReader || DocumentRegistry.shared.accepts(reader)
    #endif
  }

  #if os(macOS)
    internal init() {
      self.init(selection: .shared, demo: .shared)
    }

    internal init(selection: CardSelection, demo: DemoMode) {
      self.demo = demo
      sourceID = demo.sourceID
      virtual = demo.isActive
      self.selection = selection
      revision = selection.revision
      target = selection.target
      binding = virtual ? nil : selection.binding
    }
  #else
    internal init() {
      self.init(transport: .reader)
    }

    internal init(transport: CardMaintenance.Transport) {
      usesReader = transport == .reader
      reader = usesReader ? DocumentRegistry.shared.soleReader : nil
      demo = .shared
      sourceID = DemoMode.shared.sourceID
      virtual = DemoMode.shared.isActive
    }
  #endif

  internal static func permitsMaintenance(_ action: DocumentSource.Maintenance) -> Bool {
    #if os(macOS)
      current?.permits(action) == true
    #else
      acceptsResult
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
    internal func permits(_ action: DocumentSource.Maintenance) -> Bool {
      guard isCurrent else { return false }
      if virtual { return true }
      return selection.maintenance == action
    }

    internal func candidate(in registry: DocumentRegistry) -> CardMaintenance.UncheckedCard? {
      guard isCurrent, !virtual, let binding else { return nil }
      return registry.candidate(for: binding, selection: selection)
    }
  #endif

  #if os(iOS)
    internal func readerCandidate() -> CardMaintenance.UncheckedCard? {
      guard !virtual, let reader, isCurrent else { return nil }
      return DocumentRegistry.shared.candidate(for: reader.document)
    }
  #endif

  internal func start(
    for model: CardManagementModel, _ operation: @escaping @MainActor () async -> Void
  ) {
    #if os(macOS)
      start(operation)
    #else
      model.request.start(operation)
    #endif
  }

  internal func start(_ operation: @escaping @MainActor () async -> Void) {
    Task {
      await Self.$current.withValue(self) { await operation() }
    }
  }
}
