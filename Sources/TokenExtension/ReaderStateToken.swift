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
  /// A benign empty session answers that query without pretending the
  /// card vanished. The @objc delegate requirement fixes the throwing
  /// signature even though this implementation cannot fail.
  internal func createSession(
    _: TKToken
  ) throws -> TKTokenSession {  // swiftlint:disable:this unneeded_throws_rethrows
    TKSmartCardTokenSession(token: self)
  }
}
