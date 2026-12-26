// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import Foundation
  import os

  /// Whether this device's remote use is available now: on, and no card in a
  /// reader attached to it (hierarchy specification §5.2, STPA CC-102).
  ///
  /// Read from any thread: a pairing search asks it on its own executor
  /// before it opens an endpoint. ``CardPresence`` reports the reader card.
  internal enum RemoteUseAvailability {
    private enum State {
      case interrupted
      case open
      case pending
      case rechecking
      case suspended
    }

    /// A watcher may see a card before the main actor processes slot notifications.
    ///
    /// Withdraw first even if the latest slot snapshot is already empty again.
    internal final class ReaderPriorityGate: Sendable {
      private let state = OSAllocatedUnfairLock(initialState: State.pending)

      internal var blocksPhone: Bool { state.withLock { $0 != .open } }

      internal func interrupt() {
        state.withLock { $0 = .interrupted }
      }

      internal func topologyChanged(from old: [String], to new: [String]) {
        func readers(_ names: [String]) -> [String] {
          names.filter { CardTransport.transport(forSlotNamed: $0) == .reader }.sorted()
        }
        if readers(old) != readers(new) { interrupt() }
      }

      /// Only the scan that starts after an interruption can clear it.
      @MainActor
      internal func beginScan() {
        state.withLock { current in
          if current == .interrupted { current = .rechecking }
        }
      }

      @MainActor
      internal func update(blocked: Bool, publish: (Bool) -> Void) {
        let suspend = state.withLock { current in
          guard current == .rechecking || (blocked && current != .suspended) else {
            return false
          }
          current = .suspended
          return true
        }
        if suspend { publish(true) }
        guard !blocked else { return }
        // A new interruption during withdrawal takes precedence over resuming.
        let resume = state.withLock { current in
          guard current == .pending || current == .suspended else { return false }
          current = .open
          return true
        }
        if resume { publish(false) }
      }

      @MainActor
      internal func synchronize(present: Bool) {
        update(blocked: present || !DocumentRegistry.shared.allowsPhone) { blocked in
          if blocked { DocumentRegistry.shared.withdrawPhone() }
          guard PersistentTokenRegistry.dialsPhones else { return }
          PersistentTokenRegistry.shared.readerPriorityChanged(blocksPhone: blocked)
        }
      }
    }

    internal static let readerPriority = ReaderPriorityGate()

    /// Pairing waits for the same complete, empty scan as phone discovery.
    internal static var isAvailable: Bool {
      #if os(macOS)
        guard RemoteAccessGate.isEnabled else { return false }
      #endif
      return !readerPriority.blocksPhone
    }
  }
#endif
