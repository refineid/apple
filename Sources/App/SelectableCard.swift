// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// One card identity the window lists: who holds it and where it is.
internal struct SelectableCard: Equatable, Sendable {
  /// The token identifier CryptoTokenKit publishes the card under, unique
  /// to the card, so a different card in the same slot is a different row.
  internal let tokenID: String

  /// The reader slot the token was minted for.
  internal let slotName: String

  /// The holder line the identity line shows.
  internal let holderLine: String

  /// The printed card number displayed for this published token, when available.
  internal let printedSerial: String?

  internal init(tokenID: String, slotName: String, holderLine: String) {
    self.tokenID = tokenID
    self.slotName = slotName
    self.holderLine = holderLine
    self.printedSerial = TokenInstanceID.printedSerial(fromTokenIdentifier: tokenID)
  }
}
