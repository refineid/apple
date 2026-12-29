// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// One validated, local SCS signing operation.
///
/// Keep the service evidence separate from the bytes to sign. A direct
/// request has no agreement key. An execute uses the key from the verified
/// begin. The transaction secret stays with the transaction manager.
public struct ScsSignRequest: Sendable {
  /// Only a handshake can use either role.
  public enum Operation: Sendable {
    /// Direct or execute challenge for the authentication key.
    case authenticationChallenge(serverKey: String?)

    /// Response JWT and the signed service request that selected the role.
    case beginHandshake(ScsSignPurpose, serviceRequest: Data)

    /// DER signed attributes for a qualified signature.
    case cmsPades(documentDigest: Data, serverKey: String)

    /// Direct or execute qualified signature over the payload.
    case document(serverKey: String?)
  }

  /// The checked operation, independent of any UI label.
  public let operation: Operation

  /// The exact certificate selected before authorization.
  public let expectedLeaf: Data

  /// The hash applied to the message before signing.
  public let hash: SigningHash

  /// The exact bytes the card signs after hashing.
  public let data: Data

  /// The requesting site's reported HTTPS origin, when present.
  public let origin: String?

  /// Monotonic bound across reader access and the holder prompt.
  internal let deadline: DispatchTime

  /// Backends recheck this before each credential operation.
  public var isExpired: Bool { DispatchTime.now() >= deadline }

  /// The only role this operation may use.
  public var purpose: ScsSignPurpose {
    switch operation {
    case .authenticationChallenge:
      .authentication
    case .beginHandshake(let role, _):
      role
    case .cmsPades, .document:
      .qualified
    }
  }

  /// Lowercase hexadecimal SHA-256 fingerprint for the consent prompt.
  public var sha256Hex: String {
    if case .cmsPades(let digest, _) = operation {
      return ScsConsentDetails.sha256Hex(of: digest)
    }
    return ScsConsentDetails.sha256Hex(of: data)
  }

  /// Check the card response against the selected leaf and exact message.
  public func verifiedSignature(_ raw: Data) throws -> Data {
    guard let certificate = SecCertificateCreateWithData(nil, expectedLeaf as CFData),
      let key = SecCertificateCopyKey(certificate),
      let profile = CardKeyProfile.resolve(fromCertificate: certificate),
      let function = WebEidHashFunction.allCases.first(where: { $0.signingHash == hash }),
      let digest = function.digest(data),
      WebEidCrypto.verifyRawSignature(
        raw, overDigest: digest, hashFunction: function, profile: profile, publicKey: key)
    else { throw ScsBackendFailure.signingUnavailable("invalid SCS signature") }
    return raw
  }
}
