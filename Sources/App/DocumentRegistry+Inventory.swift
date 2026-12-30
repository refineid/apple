// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

extension DocumentRegistry {
  #if os(macOS)
    /// A physical reader can stay connected while the status window shows a virtual card.
    internal static var readersForDisplay: DocumentRegistry? {
      DemoMode.shared.isActive ? nil : shared
    }
  #endif

  /// Travel reading depends on a local document, independently of eID activation.
  internal var hasReaderTravelDocument: Bool {
    insertions.values.contains { insertion in
      documents[insertion.documentID]?.kind.capabilities.supportsCanTravelDocument == true
    }
  }

  internal var singlePassport: LocalInsertion? {
    let passports = insertions.values.filter { documents[$0.documentID]?.kind == .finnishPassport }
    return passports.count == 1 ? passports.first : nil
  }

  internal var publishedIDs: Set<String> { Set(publications.values.map(\.tokenID)) }
  internal var publishedSlots: Set<String> { Set(publications.keys) }

  internal var bindings: [String: DocumentID] {
    insertions.mapValues(\.documentID)
  }

  internal func accepts(_ prompt: ScopedDriverAsk) -> Bool {
    prompts[prompt.slotName] == prompt && prompt.ask != .cardSlot
  }

  internal func activationDocument(in slot: String) -> DocumentID? {
    guard activations.count == 1, let card = activations.values.first,
      card.slotName == slot
    else { return nil }
    return card.documentID
  }

  internal func answered(_ prompt: ScopedDriverAsk) -> Bool {
    if publications[prompt.slotName] != nil { return true }
    if activationDocument(in: prompt.slotName) != nil { return true }
    guard let next = prompts[prompt.slotName] else { return false }
    return next.insertionID != prompt.insertionID
  }
}
