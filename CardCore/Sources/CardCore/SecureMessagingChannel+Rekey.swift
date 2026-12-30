// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Secure-messaging session key rotation for Chip Authentication v1
/// (BSI TR-03110-3 section 3.4; ICAO Doc 9303 Part 11 section 6.2).
extension SecureMessagingChannel {
  /// Rotates `Kenc` and `Kmac` to fresh AES-256 keys derived from the
  /// Chip Authentication shared secret and resets the send-sequence counter
  /// to zero.
  public func rekey(fromSharedSecret secret: Data) throws {
    guard !failed else { throw Failure.desynchronized }
    guard
      let keys = PaceSessionKeys(
        encryptionKey: PaceKeyDerivation.derivedKey(from: secret, for: .encryption),
        macKey: PaceKeyDerivation.derivedKey(from: secret, for: .mac)
      )
    else {
      throw Failure.malformedResponse
    }
    freshCanSelection = false
    freshCanRoot = false
    pkcs15Selected = false
    encryptionKey = keys.encryptionKey
    macKey = keys.macKey
    sendSequenceCounter = keys.initialSendSequenceCounter
  }

  /// Marks this secure-messaging channel desynchronized so all subsequent
  /// exchanges fail-stop without reaching the card.
  public func poison() {
    freshCanSelection = false
    freshCanRoot = false
    pkcs15Selected = false
    failed = true
  }
}
