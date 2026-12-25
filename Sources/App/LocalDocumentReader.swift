// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation

/// Owns live handles for the local catalog.
@MainActor
internal final class LocalDocumentReader {
  private var states: [DocumentID: LocalRetryState] = [:]
  private var adapter = SmartCardAdapter()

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
    states = live
  }

  /// Only a live identity token has passed the driver's activation check.
  internal func source(
    for insertion: LocalInsertion, kind: DocumentKind, lifecycle: DocumentLifecycle
  ) -> DocumentSource? {
    let state = states[insertion.documentID]
    let activation: ActivationReadiness =
      lifecycle == .awaitingActivation ? .ready : (state == nil ? .undecided : .alreadyActivated)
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
