// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import os

/// One uninterrupted selection of an attached reader or the built-in antenna.
///
/// A clear interval ends as soon as the external inventory ceases to be clear.
internal enum CardSessionRoute: Equatable, Sendable {
  case antenna(UUID)
  case reader(DocumentRegistry.SoleReader)
  case unavailable

  /// Slot callbacks and card workers run off the main actor.
  ///
  /// Interrupt the selection even when two callbacks precede one recount.
  internal final class Monitor: Sendable {
    private let route = OSAllocatedUnfairLock<CardSessionRoute?>(initialState: .unavailable)

    internal func interrupt() {
      route.withLock { $0 = nil }
      #if os(iOS) && REFINEID_LOCAL_CARD
        HeldPin1.shared.clear()
      #endif
    }

    internal func topologyChanged(from old: [String], to new: [String]) {
      func external(_ names: [String]) -> [String] {
        names.filter { CardTransport.transport(forSlotNamed: $0) == .reader }.sorted()
      }
      if external(old) != external(new) { interrupt() }
    }

    internal func beginScan() {
      route.withLock { if $0 == nil { $0 = .unavailable } }
    }

    internal func publish(_ selection: CardSessionRoute) {
      route.withLock { if $0 != nil { $0 = selection } }
    }

    internal func permits(_ selection: CardSessionRoute) -> Bool {
      selection != .unavailable && route.withLock { $0 == selection }
    }
  }

  internal var usesReader: Bool {
    if case .reader = self { return true }
    return false
  }

  @MainActor internal var isCurrent: Bool {
    isCurrent(in: .shared)
  }

  @MainActor
  internal func isCurrent(in registry: DocumentRegistry) -> Bool {
    guard self == registry.sessionRoute, registry.routeMonitor.permits(self) else { return false }
    switch self {
    case .reader(let choice):
      return registry.accepts(choice)
    case .antenna:
      return true
    case .unavailable:
      return false
    }
  }

  internal func resolving(
    priority: SmartCardAdapter.ReaderPriority, choice: DocumentRegistry.SoleReader?
  ) -> Self {
    switch priority {
    case .clear:
      if case .antenna = self { return self }
      return .antenna(UUID())
    case .occupied:
      return choice.map(Self.reader) ?? .unavailable
    case .uncertain, .pending:
      return .unavailable
    }
  }
}
