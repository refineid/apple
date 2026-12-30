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
    private let form: DocumentRegistry.ReaderForm?
    internal let retries: LocalRetryState?
  #endif

  internal var isCurrent: Bool {
    guard sourceID == demo.sourceID, virtual == demo.isActive else { return false }
    #if os(macOS)
      return virtual
        || (revision == selection.revision && target == selection.target
          && binding == selection.binding)
    #else
      if virtual || !usesReader { return true }
      return form != nil && form == DocumentRegistry.shared.readerForm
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
      form = usesReader ? DocumentRegistry.shared.readerForm : nil
      retries = form.flatMap { DocumentRegistry.shared.reader.retries(for: $0.reader.document) }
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
    if let source = current?.retries, !DemoMode.shared.isActive {
      CredentialRetryHealth.shared.invalidate(source)
    }
  }

  /// An absent or stale snapshot cannot confirm the old retry count.
  internal static func acceptsMutation(_ snapshot: CardMaintenance.Snapshot?) -> Bool {
    if snapshot == nil || !acceptsResult { invalidateReading() }
    return acceptsResult
  }

  internal static func publish(_ report: CredentialProbeReport?) {
    guard acceptsResult else { return }
    if let source = current?.retries, !DemoMode.shared.isActive {
      CredentialRetryHealth.shared.receive(report, from: source)
      return
    }
    #if os(iOS)
      if current?.usesReader == false || DemoMode.shared.isActive {
        CredentialRetryHealth.shared.update(report)
      }
    #endif
  }

  /// Only the request holding this exact empty token can update its two flags.
  internal static func recordReaderActivation(_ needs: CardActivationNeeds) {
    guard let current, current.isCurrent, !current.virtual else { return }
    #if os(macOS)
      guard case .activation(_, let mint) = current.binding else { return }
    #else
      guard let mint = current.form?.activation else { return }
    #endif
    DocumentRegistry.shared.recordActivation(needs, for: mint)
  }

  internal static func reportInitialPin2() {
    guard let current, !DemoMode.shared.isActive else { return }
    guard current.isCurrent else {
      invalidateReading()
      return
    }
    if let source = current.retries {
      CredentialRetryHealth.shared.markChange(from: source)
    } else {
      #if os(iOS)
        if !current.usesReader {
          CredentialRetryHealth.shared.markPin2RequiresChangeBeforeSigning()
        }
      #endif
    }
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
      guard !virtual, let form, isCurrent else { return nil }
      return DocumentRegistry.shared.candidate(for: form.reader.document)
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
