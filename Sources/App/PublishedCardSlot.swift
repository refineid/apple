// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit

/// A published CryptoTokenKit card token and its local reader slot.
internal struct PublishedCardSlot: Equatable, Sendable {
  internal let tokenID: String
  internal let slotName: String

  /// The printed card number encoded by the token when available.
  internal var printedSerial: String? {
    TokenInstanceID.printedSerial(fromTokenIdentifier: tokenID)
  }

  /// Ignore configured NFC identities and tokens without a reader slot.
  @MainActor
  internal static func snapshot(_ identifiers: [String], from watcher: TKTokenWatcher) -> [Self] {
    identifiers.compactMap { identifier in
      guard
        ActivationTokenIdentity.isEvent(tokenID: identifier)
          || CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: identifier),
        let slot = watcher.tokenInfo(forTokenID: identifier)?.slotName, !slot.isEmpty,
        CardTransport.transport(forSlotNamed: slot) == .reader
      else { return nil }
      return Self(tokenID: identifier, slotName: slot)
    }
  }
}
