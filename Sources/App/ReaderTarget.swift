// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Which reader slots a card operation the app starts may reach.
///
/// With several cards in readers, the card an operation spends a PIN on is
/// the one the holder chose, never whichever card answers first.
internal enum ReaderTarget: Equatable, Sendable {
  /// Every occupied reader slot, tried in the system's naming order.
  case anyReader

  /// Only the slot of this name.
  case slot(String)

  /// No slot: several cards are present and none is chosen.
  case unchosen

  /// The slot names among `occupied` an operation may use, in their order.
  internal func admits(_ occupied: [String]) -> [String] {
    occupied.filter { admits(slotNamed: $0) }
  }

  /// Whether this target permits an operation to use a named slot.
  internal func admits(slotNamed slotName: String) -> Bool {
    switch self {
    case .anyReader:
      true

    case .slot(let name):
      slotName == name

    case .unchosen:
      false
    }
  }
}
