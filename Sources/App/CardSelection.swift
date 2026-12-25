// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import Foundation
  import Observation

  /// The cards in this Mac's readers and the one the holder chose.
  ///
  /// One card needs no choice. With two or more, none is chosen until the
  /// holder picks a line, and a chosen card that leaves takes the choice
  /// with it. Every card operation the window starts goes to ``target``.
  @MainActor
  @Observable
  internal final class CardSelection {
    /// Whether the activation form can target exactly one reader slot.
    internal enum ActivationTarget: Equatable {
      case ambiguous
      case noActivation
      case slot(String)
    }

    /// The one selection the window and its card operations share.
    internal static let shared = CardSelection(registry: .shared, health: .shared)

    /// The collation the lines are ordered by: Finnish, where the letters
    /// a-ring, a-diaeresis and o-diaeresis follow z, as they do in Swedish.
    nonisolated private static let collation = Locale(identifier: "fi_FI")

    /// How many cards it takes for the holder to choose one.
    private static let choiceCount = 2

    private let registry: DocumentRegistry
    private let health: CredentialRetryHealth

    /// The listed cards, ordered by holder line.
    internal private(set) var cards: [DocumentChoice] = []

    /// The insertion of the card the holder chose; nil while none is.
    private var chosenDocumentID: DocumentID?

    /// The target identified by the current activation tokens.
    internal var activationTarget: ActivationTarget {
      let slots = registry.activations.values
      guard let first = slots.first else { return .noActivation }
      return slots.count == 1 ? .slot(first.slotName) : .ambiguous
    }

    internal var local: LocalCardRecovery? {
      didSet { synchronizeHealth() }
    }

    internal var retries: LocalRetryState? {
      guard activationTarget == .noActivation else { return nil }
      if let local { return local.retries }
      guard let document = requestDocument, let owner = registry.reader.retries(for: document),
        owner.publication?.tokenID == selectedCard?.tokenID
      else { return nil }
      return owner
    }

    /// The listed card explicitly chosen by the holder.
    internal var chosenCard: DocumentChoice? {
      guard let chosenDocumentID else { return nil }
      return cards.first { $0.documentID == chosenDocumentID }
    }

    /// The explicitly chosen card or the sole published card.
    internal var selectedCard: DocumentChoice? {
      cards.count == 1 ? cards.first : chosenCard
    }

    /// A named slot cannot silently redirect an earlier choice to a replacement.
    internal var requestDocument: DocumentID? {
      resolve(in: registry)
    }

    internal var permitsSigning: Bool {
      activationTarget == .noActivation && !awaitsChoice
    }

    /// Whether the holder must choose a card before it can be used.
    internal var awaitsChoice: Bool {
      target == .unchosen
    }

    /// The slots a card operation may reach now.
    internal var target: ReaderTarget {
      switch activationTarget {
      case .ambiguous:
        return .unchosen

      case .noActivation:
        break

      case .slot(let slotName):
        return .slot(slotName)
      }
      if let local { return .slot(local.slotName) }
      if let selectedCard { return .slot(selectedCard.slotName) }
      return cards.isEmpty ? .anyReader : .unchosen
    }

    internal convenience init(registry: DocumentRegistry) {
      self.init(registry: registry, health: CredentialRetryHealth())
    }

    internal init(registry: DocumentRegistry, health: CredentialRetryHealth) {
      self.registry = registry
      self.health = health
      registry.catalogChanged = { [weak self] in self?.synchronizeHealth() }
    }

    /// `cards` ordered by holder line in Finnish collation; equal lines
    /// by reader slot, then by token.
    nonisolated internal static func ordered(_ cards: [DocumentChoice]) -> [DocumentChoice] {
      cards.sorted { lhs, rhs in
        let byName = lhs.holderLine.compare(
          rhs.holderLine, options: [.caseInsensitive], range: nil, locale: collation)
        if byName != .orderedSame {
          return byName == .orderedAscending
        }
        if lhs.slotName != rhs.slotName {
          return lhs.slotName < rhs.slotName
        }
        return lhs.tokenID < rhs.tokenID
      }
    }

    internal func synchronizeHealth() {
      if health === CredentialRetryHealth.shared, DemoMode.shared.isActive { return }
      health.select(retries)
    }

    internal func resolve(in registry: DocumentRegistry) -> DocumentID? {
      guard let live = registry.binding(for: target) else { return nil }
      if case .slot(let name) = activationTarget {
        return registry.activationDocument(in: name) == live ? live : nil
      }
      guard let selectedCard, selectedCard.documentID == live,
        registry.publishedIDs.contains(selectedCard.tokenID)
      else { return nil }
      return live
    }

    /// Lists `read`: ordered by holder line, the choice kept only while
    /// its card is still among two or more.
    internal func show(_ read: [DocumentChoice]) {
      defer { synchronizeHealth() }
      let ordered = Self.ordered(read)
      if let chosenDocumentID,
        ordered.count < Self.choiceCount
          || !ordered.contains(where: { $0.documentID == chosenDocumentID })
      {
        self.chosenDocumentID = nil
      }
      if ordered != cards {
        cards = ordered
      }
    }

    /// Chooses the listed card with this insertion ID; one not listed chooses
    /// nothing.
    internal func choose(_ documentID: DocumentID?) {
      defer { synchronizeHealth() }
      guard
        cards.count >= Self.choiceCount,
        let documentID,
        let card = cards.first(where: { $0.documentID == documentID })
      else {
        chosenDocumentID = nil
        return
      }
      chosenDocumentID = card.documentID
    }

    /// Reads the holder lines of the published card tokens in local slots.
    internal func reload() async {
      await registry.choices(apply: show)
    }
  }

#endif
