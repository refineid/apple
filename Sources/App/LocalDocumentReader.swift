// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation
import Observation

/// Owns live handles for the local catalog.
@Observable
@MainActor
internal final class LocalDocumentReader {
  private var states: [DocumentID: LocalRetryState] = [:]
  @ObservationIgnored private var adapter = SmartCardAdapter()

  internal var suspendedDocuments: Set<DocumentID> { adapter.suspendedDocuments }

  internal func retries(for document: DocumentID) -> LocalRetryState? {
    states[document]
  }

  internal func reconcile(
    _ publications: [String: PublishedCardSlot],
    bindings: [String: DocumentID],
    changed: @escaping () -> Void
  ) {
    var live: [DocumentID: LocalRetryState] = [:]
    for (slot, publication) in publications {
      guard let document = bindings[slot] else { continue }
      if let state = states[document], state.publication == publication {
        live[document] = state
      } else {
        live[document] = LocalRetryState(publication: publication, changed: changed)
      }
    }
    #if os(iOS)
      // A phone can use its attached reader before CTK mints a token.
      // Keep that reading separate from any later publication.
      for document in bindings.values where live[document] == nil {
        if let prior = states[document], prior.publication == nil {
          live[document] = prior
        } else {
          live[document] = LocalRetryState(publication: nil, changed: changed)
        }
      }
    #endif
    if states.count != live.count || live.contains(where: { states[$0.key] !== $0.value }) {
      states = live
    }
  }

  /// Estonian generations require a resolved eID application on this publication.
  internal func kind(for insertion: LocalInsertion) -> DocumentKind {
    let observed = DocumentKind(model: insertion.observation.cardModel)
    guard observed == .unrecognized else { return observed }
    switch states[insertion.documentID]?.numbering {
    case .estonian2018:
      return .estonianId2018
    case .estonian2025:
      return .estonianId2025
    case .citizen, .organization, nil:
      return .unrecognized
    }
  }

  /// Only a live identity token has passed the driver's activation check.
  internal func source(
    for insertion: LocalInsertion, kind: DocumentKind, lifecycle: DocumentLifecycle
  ) -> DocumentSource? {
    let state = states[insertion.documentID]
    let activation: ActivationReadiness =
      lifecycle == .awaitingActivation
      ? .ready : (state?.publication == nil ? .undecided : .alreadyActivated)
    return DocumentSource(
      local: insertion.readerID, kind: kind, lifecycle: lifecycle,
      certificates: kind.capabilities.canAuthenticate ? state?.certificates : nil,
      pinStatus: state?.report.map(PinStatus.init(report:)),
      activation: activation, at: Date())
  }

  internal func observe(
    _ observations: [ReaderSlotObservation], slots: [String: TKSmartCardSlot]
  ) -> [LocalInsertion] {
    adapter.observe(observations, slots: slots)
  }

  internal func isCurrent(_ insertion: LocalInsertion) -> Bool {
    adapter.isCurrent(insertion)
  }

  internal func candidate(_ insertion: LocalInsertion) -> CardMaintenance.UncheckedCard? {
    adapter.candidate(insertion)
  }
}
