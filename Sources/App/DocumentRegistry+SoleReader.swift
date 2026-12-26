// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension DocumentRegistry {
  /// A form without a slot picker needs one uninterrupted, unambiguous insertion.
  internal struct SoleReader: Hashable {
    internal let document: DocumentID
    internal let revision = UUID()

    fileprivate init(_ document: DocumentID) {
      self.document = document
    }
  }

  internal func resolvedSoleReader(
    _ next: [String: LocalInsertion], inventory: SmartCardAdapter.Inventory
  ) -> SoleReader? {
    let occupied = inventory.observations.filter(\.isCardPresent)
    if inventory.priority == .occupied, occupied.count == 1, let slot = occupied.first,
      slot.state == .validCard, let insertion = next[slot.name], next.count == 1,
      insertion.observation == slot
    {
      if soleReader?.document == insertion.documentID { return soleReader }
      return SoleReader(insertion.documentID)
    }
    return nil
  }

  internal func accepts(_ choice: SoleReader?) -> Bool {
    guard let choice, choice == soleReader,
      let insertion = insertions.values.first(where: { $0.documentID == choice.document })
    else { return false }
    return isCurrent(reader, insertion)
  }
}
