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
