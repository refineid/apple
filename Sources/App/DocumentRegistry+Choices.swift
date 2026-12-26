// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension DocumentRegistry {
  internal func choices(apply: ([DocumentChoice]) -> Void) async {
    lookupGeneration &+= 1
    let generation = lookupGeneration
    let captured = bindings
    let published = publications
    let owners = captured.compactMapValues { reader.retries(for: $0) }
    let found = await Task.detached(priority: .utility) {
      published.values.compactMap { item -> (DocumentChoice, DocumentCertificates?)? in
        guard let document = captured[item.slotName],
          let identity = PublishedIdentityName.identity(ofTokenIdentifier: item.tokenID)
        else { return nil }
        return (
          DocumentChoice(publication: item, holderLine: identity.holder, documentID: document),
          identity.certificates
        )
      }
    }.value
    guard !Task.isCancelled, generation > appliedGeneration else { return }
    guard captured == bindings, published == publications,
      owners.allSatisfy({ captured[$0.key].flatMap(reader.retries(for:)) === $0.value })
    else { return }
    appliedGeneration = generation
    for owner in owners.values { owner.certificates = nil }
    let live = found.map { row, certificates in
      owners[row.slotName]?.certificates = certificates
      return row
    }
    names = Dictionary(uniqueKeysWithValues: live.map { ($0.documentID, $0.holderLine) })
    rebuild()
    apply(live.filter { documents[$0.documentID]?.holderLine == $0.holderLine })
  }
}

#if os(macOS)
  extension DocumentRegistry {
    /// One local source for the lifetime of a form or browser request.
    ///
    /// The publication owner changes even if the same token returns.
    /// Activation uses its mint because it has no retry owner yet.
    internal enum LocalBinding: Equatable {
      case activation(DocumentID, String)
      case published(DocumentID, LocalRetryState)
      case recovered(LocalCardRecovery)

      internal var document: DocumentID? {
        switch self {
        case .activation(let identifier, _), .published(let identifier, _):
          identifier

        case .recovered:
          nil
        }
      }

      @MainActor internal var retries: LocalRetryState? {
        switch self {
        case .activation:
          nil

        case .published(_, let state):
          state

        case .recovered(let recovery):
          recovery.retries
        }
      }

      internal static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.activation(let first, let mint), .activation(let second, let other)):
          first == second && mint == other

        case (.published(let first, let owner), .published(let second, let other)):
          first == second && owner === other

        case (.recovered(let first), .recovered(let second)):
          first === second

        default:
          false
        }
      }
    }

    /// Resolve from one snapshot without falling back to a slot search.
    internal func resolveLocal(_ selection: CardSelection) -> LocalBinding? {
      if !activations.isEmpty {
        guard activations.count == 1, let (mint, insertion) = activations.first,
          insertions[insertion.slotName] == insertion
        else { return nil }
        return .activation(insertion.documentID, mint)
      }
      if let recovery = selection.local { return .recovered(recovery) }
      guard let choice = selection.selectedCard,
        let insertion = insertions[choice.slotName], insertion.documentID == choice.documentID,
        let publication = publications[choice.slotName], publication.tokenID == choice.tokenID,
        let state = reader.retries(for: choice.documentID), state.publication == publication
      else { return nil }
      return .published(choice.documentID, state)
    }

    internal func maintenance(for selection: CardSelection) -> DocumentSource.Maintenance? {
      switch resolveLocal(selection) {
      case .activation(let identifier, _), .published(let identifier, _):
        documents[identifier]?.source.maintenance

      case .recovered:
        .managePins

      case nil:
        nil
      }
    }

    internal func permitsSigning(for selection: CardSelection) -> Bool {
      switch resolveLocal(selection) {
      case .published(let document, let state):
        return !state.requiresChange && documents[document]?.source.canRequestLocalSignature == true

      case .recovered(let recovery):
        return !recovery.retries.requiresChange && recovery.source?.canRequestLocalSignature == true

      case .activation, nil:
        return false
      }
    }

    internal func candidate(
      for binding: LocalBinding, selection: CardSelection
    ) -> CardMaintenance.UncheckedCard? {
      guard resolveLocal(selection) == binding else { return nil }
      switch binding {
      case .recovered(let recovery):
        return recovery.candidate()

      case .activation(let identifier, _), .published(let identifier, _):
        return candidate(for: identifier)
      }
    }
  }
#endif
