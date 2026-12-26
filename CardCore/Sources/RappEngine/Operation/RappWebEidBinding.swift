// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Web eID challenge and card binding for one fresh login (RAPP section 9.2).
public struct RappWebEidBinding: Equatable, Sendable {
  /// The requesting origin validated at admission.
  public let origin: String
  /// Authentication leaf selected from the current card status.
  public let certificate: RappCertificateFingerprint
  /// Digest of the browser nonce, never the clear challenge.
  public let nonceHash: Data

  /// Carries the binding through the operation bridge.
  public init(origin: String, certificate: RappCertificateFingerprint, nonceHash: Data) {
    self.origin = origin
    self.certificate = certificate
    self.nonceHash = nonceHash
  }

  internal static func take(origin: String, from payload: inout [String: WireValue]) throws -> Self
  {
    guard case .bytes(let bytes) = payload.removeValue(forKey: "certificate_fingerprint"),
      let fingerprint = RappCertificateFingerprint(received: bytes),
      case .bytes(let hash) = payload.removeValue(forKey: "nonce_hash")
    else { throw CardOperationError.invalidField(field: "web_eid_authenticate") }
    return Self(origin: origin, certificate: fingerprint, nonceHash: hash)
  }

  internal func matches(
    key: CardKeyProfile, algorithm: SignatureAlgorithm, digest: Data
  ) -> Bool {
    guard nonceHash.count == digest.count else { return false }
    let bytes = Data(origin.utf8)
    switch (key, algorithm) {
    case (.ecdsaP256, .ecdsaSha256), (.rsa2048, .rsaPkcs1Sha256), (.rsa3072, .rsaPkcs1Sha256):
      return digest == Data(SHA256.hash(data: Data(SHA256.hash(data: bytes)) + nonceHash))

    case (.ecdsaP384, .ecdsaSha384):
      return digest == Data(SHA384.hash(data: Data(SHA384.hash(data: bytes)) + nonceHash))

    default:
      return false
    }
  }
}
