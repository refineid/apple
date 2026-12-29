// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// The SHA-256 digest of a DER-encoded card certificate.
///
/// The authentication leaf names the card on offer (RAPP section 8.4).
/// SCS additionally binds the selected signing leaf (section 9.5).
public struct RappCertificateFingerprint: Hashable, Sendable {
  /// Byte length of a SHA-256 digest (§7.1 `bstr .size 32`).
  internal static let byteCount = SHA256.byteCount

  internal let digest: Data

  /// The fingerprint's bytes, for keeping where the custodian can read them
  /// while the phone is locked.
  public var storedBytes: Data {
    digest
  }

  /// The fingerprint of a DER certificate, or nil for an empty input.
  public init?(certificate: Data) {
    guard !certificate.isEmpty else { return nil }
    digest = Data(SHA256.hash(data: certificate))
  }

  /// A fingerprint this device kept itself, as ``storedBytes`` gave it.
  public init?(stored: Data) {
    self.init(received: stored)
  }

  /// A received fingerprint: 32 bytes, not all zero, since 32 zero bytes
  /// stand for an absent card.
  internal init?(received: Data) {
    guard received.count == Self.byteCount, received.contains(where: { $0 != 0 }) else {
      return nil
    }
    digest = received
  }
}
