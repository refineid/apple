// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import CryptoKit
  import Foundation
  import RappEngine
  import Security

  /// An SCS operation after the browser host has removed the document bytes.
  public struct ScsRemoteSignature: Sendable {
    internal static let refused = ScsBackendFailure.policyRefused("invalid SCS operation")
    internal static let lifetime: UInt64 = 60_000
    internal static var now: UInt64 { RappPlatformClock().monotonicMilliseconds() }

    /// Origin, phase and the two leaf bindings for this signature.
    public let binding: RappScsBinding
    /// Profile derived from the exact selected leaf.
    public let keyProfile: RappOperationDriver.KeyProfile
    /// Scheme supported by this leaf and SCS.
    public let algorithm: RappOperationDriver.SignatureAlgorithm
    /// Only the digest is submitted to the card.
    public let digest: Data
    /// Absolute, device-local monotonic deadline.
    ///
    /// Never encoded as wall time.
    public let deadline: UInt64

    internal var purpose: ScsSignPurpose {
      binding.kind == .authentication ? .authentication : .qualified
    }

    internal var keyAlgorithm: ScsKeyAlgorithm {
      keyProfile.cardKeyProfile.keyType == kSecAttrKeyTypeRSA as String ? .rsa : .ecdsa
    }

    internal var hash: SigningHash { algorithm.signingAlgorithm.hash }

    internal func function() throws -> WebEidHashFunction {
      guard let function = WebEidHashFunction.allCases.first(where: { $0.signingHash == hash }),
        algorithm != .ecdsaSHA224, algorithm != .rsaPssSHA256,
        (algorithm.signingAlgorithm.scheme == .ecdsa) == (keyAlgorithm == .ecdsa)
      else { throw Self.refused }
      return function
    }

    internal func check(authentication: Data, leaf: Data) throws {
      guard
        RappCertificateFingerprint(certificate: authentication)
          == binding.authenticationFingerprint,
        RappCertificateFingerprint(certificate: leaf) == binding.certificateFingerprint,
        (authentication == leaf) == (purpose == .authentication),
        let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
        CardKeyProfile.resolve(fromCertificate: certificate) == keyProfile.cardKeyProfile,
        ScsOriginPolicy.refusal(forPresentOrigin: binding.origin) == nil,
        try function().digest(Data())?.count == digest.count
      else { throw Self.refused }
    }

    internal func verify(signature: Data, leaf: Data) throws {
      guard let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
        let key = SecCertificateCopyKey(certificate),
        try WebEidCrypto.verifyRawSignature(
          signature, overDigest: digest, hashFunction: function(),
          profile: keyProfile.cardKeyProfile, publicKey: key)
      else { throw Self.refused }
    }
  }
#endif
