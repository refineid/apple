// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// A published CryptoTokenKit card token and its local reader slot.
internal struct PublishedCardSlot: Equatable, Sendable {
  internal let tokenID: String
  internal let slotName: String

  /// The printed card number encoded by the token when available.
  internal var printedSerial: String? {
    TokenInstanceID.printedSerial(fromTokenIdentifier: tokenID)
  }
}
