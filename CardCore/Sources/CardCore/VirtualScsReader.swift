// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import CryptoKit
  import Foundation
  import Security

  /// An isolated reader for loopback integration tests.
  ///
  /// It has no access to the user's cards, persistent tokens or pairing store.
  public final class VirtualScsReader: ScsSigningBackend, Sendable {
    private struct Identity: Sendable {
      let key: P384.Signing.PrivateKey
      let leaf: Data

      init(_ role: CardSigningKey) throws {
        let generated = P384.Signing.PrivateKey()
        key = generated
        leaf = try MockCardCertificate.scsLeaf(key: generated, role: role)
      }
    }

    private let authentication: Identity
    private let qualified: Identity
    private let origin: String

    /// Admit only the harness before a request can consume a transaction.
    public var requiredOrigin: String? { origin }

    /// One test insertion per reader.
    public let documentBinding: ScsDocumentBinding? = ScsDocumentBinding(
      selection: UUID(), source: UUID())

    /// Restrict every test signature to the designated HTTPS fixture.
    public init(origin: String) throws {
      guard ScsOriginPolicy.refusal(forPresentOrigin: origin) == nil else {
        throw ScsBackendFailure.policyRefused("invalid test origin")
      }
      self.origin = origin
      authentication = try Identity(.authentication)
      qualified = try Identity(.qualifiedSignature)
    }

    private func identity(for purpose: ScsSignPurpose) -> Identity {
      purpose == .authentication ? authentication : qualified
    }

    /// The synthetic leaf for this role.
    public func certificateChain(for purpose: ScsSignPurpose) -> [Data] {
      [identity(for: purpose).leaf]
    }

    /// Both roles use separate P-384 keys.
    public func keyAlgorithm(for _: Data) -> ScsKeyAlgorithm? { .ecdsa }

    #if canImport(RappEngine)
      /// Emulate a card command on a digest approved by the virtual custodian.
      internal func signDigest(_ authorization: ScsCustodian.Authorization) throws -> Data {
        let selected = identity(for: authorization.purpose)
        guard authorization.origin == origin, authorization.leaf == selected.leaf,
          !authorization.isExpired,
          let function = WebEidHashFunction.allCases.first(where: { function in
            function.signingHash == authorization.hash
          }),
          function != .sha224, authorization.digest.count == function.digestByteCount
        else { throw ScsRemoteSignature.refused }
        let attributes: [CFString: Any] = [
          kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
          kSecAttrKeyClass: kSecAttrKeyClassPrivate,
          kSecAttrKeySizeInBits: CardKeyProfile.ecdsaP384.keySizeInBits,
        ]
        guard
          let key = SecKeyCreateWithData(
            selected.key.x963Representation as CFData, attributes as CFDictionary, nil),
          let der = SecKeyCreateSignature(
            key, function.ecdsaDigestAlgorithm, authorization.digest as CFData, nil),
          let raw = CardKeyProfile.ecdsaP384.rawSignature(fromWire: der as Data)
        else { throw ScsBackendFailure.signingUnavailable("virtual signature failed") }
        return raw
      }
    #endif

    /// Sign only on behalf of the local test site.
    public func sign(_ request: ScsSignRequest) throws -> Data {
      guard !request.isExpired, request.origin == origin,
        request.expectedLeaf == identity(for: request.purpose).leaf
      else {
        throw ScsBackendFailure.policyRefused("unexpected test origin")
      }
      let key = identity(for: request.purpose).key
      let signature: P384.Signing.ECDSASignature
      switch request.hash {
      case .sha256:
        signature = try key.signature(for: SHA256.hash(data: request.data))
      case .sha384:
        signature = try key.signature(for: SHA384.hash(data: request.data))
      case .sha512:
        signature = try key.signature(for: SHA512.hash(data: request.data))
      default:
        throw ScsBackendFailure.policyRefused("unsupported test hash")
      }
      return try request.verifiedSignature(signature.rawRepresentation)
    }
  }
#endif
