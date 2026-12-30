// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation

/// An insertion-scoped setup event with no certificates or keys.
internal final class ReaderStateToken: TKSmartCardToken, TKTokenDelegate {
  internal init(
    smartCard: TKSmartCard,
    aid: Data?,
    tokenDriver: TKSmartCardTokenDriver,
    instanceID: String
  ) {
    super.init(
      smartCard: smartCard,
      aid: aid,
      instanceID: instanceID,
      tokenDriver: tokenDriver
    )
    delegate = self
    configuration.keychainItems = []
  }

  /// CryptoTokenKit asks every token for sessions while discovering its
  /// metadata, even when it has no keychain items.
  ///
  /// Keep the empty session bound to the exact setup token that requested it.
  internal func createSession(_ token: TKToken) throws -> TKTokenSession {
    guard token === self else { throw TKError(.tokenNotFound) }
    return TKSmartCardTokenSession(token: self)
  }
}
