// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// Binds a UI request to the insertion visible before the first suspension.
///
/// A batch, including each separate document, inherits the same binding.
@MainActor
internal struct CardRequest {
  #if os(macOS)
    @TaskLocal internal static var current: Self?
    internal let local = CardSelection.shared.local
    internal let target = CardSelection.shared.target
    internal let document = CardSelection.shared.requestDocument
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
