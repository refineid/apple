// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Identifies the empty CryptoTokenKit token published for a
/// recognized card that still needs its factory credentials changed.
///
/// It deliberately carries no keychain items. Its presence is only
/// the extension's authoritative, event-driven answer to the app;
/// an unactivated card must never be exposed as a usable identity.
public enum ActivationTokenIdentity {
  /// The prefix reserved for activation-required token instance identifiers.
  public static let instancePrefix = "activation-required-"

  /// A fresh instance for each driver mint.
  ///
  /// CryptoTokenKit supplies the slot.
  public static func instanceID() -> String {
    instanceID(for: UUID())
  }

  /// A manual retap already has a unique, single-use submission identifier.
  public static func instanceID(for submission: UUID) -> String {
    instancePrefix + submission.uuidString
  }

  /// Keep the entire activation namespace out of login identity discovery.
  public static func recognizes(tokenID: String) -> Bool {
    tokenID.contains(":" + instancePrefix)
  }

  /// Only the current driver can issue an activation event for a live slot.
  public static func isEvent(tokenID: String) -> Bool {
    let prefix = CardTokenNamespace.tokenPrefix + instancePrefix
    guard tokenID.hasPrefix(prefix),
      let nonce = UUID(uuidString: String(tokenID.dropFirst(prefix.count)))
    else { return false }
    return tokenID == prefix + nonce.uuidString
  }
}
