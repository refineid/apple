// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// One card identity the window lists: who holds it and where it is.
internal struct DocumentChoice: Equatable, Sendable {
  private let publication: PublishedCardSlot
  internal let documentID: DocumentID

  /// The holder line the identity line shows.
  internal let holderLine: String

  /// The printed card number displayed for this published token, when available.
  internal let printedSerial: String?

  internal var tokenID: String { publication.tokenID }
  internal var slotName: String { publication.slotName }

  internal init(publication: PublishedCardSlot, holderLine: String, documentID: DocumentID) {
    self.documentID = documentID
    self.publication = publication
    self.holderLine = holderLine
    self.printedSerial = publication.printedSerial
  }
}
