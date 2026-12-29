// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// The `execute` step's validation, signing, and response rules
/// (DVV SCS specification v1.3 §2.7.3), split from the transaction
/// manager so each half stays readable.
internal enum ScsTransactionExecution {
  /// Runs one decrypted `execute` payload to its encrypted answer.
  internal static func respond(
    payload: ScsExecuteDocument,
    state: ScsAgreedTransaction,
    backend: any ScsSigningBackend
  ) -> Result<String, ScsTransactionError> {
    guard let content = Data(base64Encoded: payload.content) else {
      return .failure(.badRequest("invalid execute content"))
    }
    if let refused = refusal(payload: payload, content: content, state: state) {
      return .failure(refused)
    }
    let chain = state.confirmedChain(backend)
    guard !chain.isEmpty else {
      return .failure(.forbidden("selected document changed"))
    }
    guard DispatchTime.now() < state.lifetime.deadline else {
      return .failure(.badRequest("transaction expired"))
    }
    let produced: Data
    switch signature(
      payload: payload,
      chain: chain,
      content: content,
      state: state,
      backend: backend
    ) {
    case .success(let bytes):
      produced = bytes

    case .failure(let error):
      return .failure(error)
    }
    guard state.isCurrent(on: backend) else {
      return .failure(.forbidden("selected document changed"))
    }
    return reply(payload: payload, produced: produced, chain: chain, state: state)
  }

  private static func reply(
    payload: ScsExecuteDocument,
    produced: Data,
    chain: [Data],
    state: ScsAgreedTransaction
  ) -> Result<String, ScsTransactionError> {
    let response = ScsExecuteResponseDocument(
      version: ScsValues.version,
      signatureAlgorithm: payload.hashAlgorithm + "with" + payload.signatureAlgorithm,
      signatureType: payload.signatureType,
      signature: produced.base64EncodedString(),
      chain: chain.map { certificate in
        certificate.base64EncodedString()
      },
      status: "ok",
      reasonCode: ScsValues.reasonOk,
      reasonText: "Signature generated"
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let plaintext = try? encoder.encode(response) else {
      return .failure(.internalError("serialize execute response"))
    }
    return ScsJsonWebEncryption.encrypt(plaintext: plaintext, key: state.key)
  }

  /// Why the decrypted `execute` payload is refused, or nil.
  internal static func refusal(
    payload: ScsExecuteDocument,
    content: Data,
    state: ScsAgreedTransaction
  ) -> ScsTransactionError? {
    guard payload.version == ScsValues.version else {
      return .badRequest("unsupported transaction version")
    }
    guard let hash = ScsKeyAlgorithm.hash(named: payload.hashAlgorithm), hash != .sha1 else {
      return .notImplemented("unsupported hash algorithm")
    }
    guard
      payload.signatureAlgorithm == "RSA" || payload.signatureAlgorithm == "ECDSA"
    else {
      return .notImplemented("unsupported signature algorithm")
    }
    guard
      payload.signatureType == "signature" || payload.signatureType == "cms-pades"
    else {
      return .notImplemented("unsupported signature type")
    }
    let requested = payload.hashAlgorithm + "with" + payload.signatureAlgorithm
    guard state.algorithm.scsName(hash: hash) == requested else {
      return .badRequest("signature algorithm does not match the selected key")
    }
    if state.purpose == .authentication, payload.signatureType == "cms-pades" {
      return .badRequest("CMS requires a qualified signing key")
    }
    return contentRefusal(
      payload, content: content, hash: hash, state: state)
  }

  private static func contentRefusal(
    _ payload: ScsExecuteDocument, content: Data, hash: SigningHash, state: ScsAgreedTransaction
  ) -> ScsTransactionError? {
    switch payload.contentType {
    case "data":
      break

    case "digest" where state.purpose == .authentication:
      return .badRequest("authentication requests cannot use digest content")

    case "digest" where payload.signatureType == "cms-pades":
      guard content.count == hash.digestByteCount else { return .badRequest("invalid digest") }

    case "digest":
      return .notImplemented("pre-hashed raw card signing is not implemented")

    default:
      return .badRequest("unsupported content type")
    }
    guard state.purpose == .authentication else { return nil }
    return challengeRefusal(content: content, serverKey: state.serverKey, origin: state.origin)
  }

  /// Produces the signature bytes for one validated `execute`.
  internal static func signature(
    payload: ScsExecuteDocument,
    chain: [Data],
    content: Data,
    state: ScsAgreedTransaction,
    backend: any ScsSigningBackend
  ) -> Result<Data, ScsTransactionError> {
    let purpose = state.purpose
    guard let leaf = chain.first, let hash = ScsKeyAlgorithm.hash(named: payload.hashAlgorithm)
    else { return .failure(.badRequest("invalid execute content")) }
    guard payload.signatureType == "cms-pades" else {
      do {
        return .success(
          try backend.sign(
            ScsSignRequest(
              operation: purpose == .authentication
                ? .authenticationChallenge(serverKey: state.serverKey)
                : .document(serverKey: state.serverKey),
              expectedLeaf: leaf, hash: hash, data: content, origin: state.origin,
              deadline: state.lifetime.deadline)))
      } catch {
        return .failure(.wrapping(error))
      }
    }
    let isDigest = payload.contentType == "digest"
    guard let messageDigest = isDigest ? content : computeDigest(of: content, hash: hash) else {
      return .failure(.notImplemented("unsupported hash algorithm"))
    }
    let cms: ScsDetachedCms
    switch ScsDetachedCms.prepare(
      digest: messageDigest,
      certificates: chain,
      hashName: ScsKeyAlgorithm.scsName(hash: hash)
    ) {
    case .success(let prepared):
      cms = prepared

    case .failure(let error):
      return .failure(error)
    }
    do {
      let cardSignature = try backend.sign(
        ScsSignRequest(
          operation: .cmsPades(documentDigest: messageDigest, serverKey: state.serverKey),
          expectedLeaf: leaf, hash: hash,
          data: cms.signedAttributes,
          origin: state.origin, deadline: state.lifetime.deadline
        )
      )
      return .success(try cms.signedData(signature: cardSignature, key: state.algorithm))
    } catch {
      return .failure(.wrapping(error))
    }
  }

  private static func computeDigest(of content: Data, hash: SigningHash) -> Data? {
    switch hash {
    case .sha256:
      Data(SHA256.hash(data: content))

    case .sha384:
      Data(SHA384.hash(data: content))

    case .sha512:
      Data(SHA512.hash(data: content))

    case .sha1, .sha224:
      nil
    }
  }

  private static func challengeRefusal(
    content: Data,
    serverKey: String,
    origin: String
  ) -> ScsTransactionError? {
    guard
      let challenge = String(data: content, encoding: .utf8)
    else {
      return .badRequest("authentication challenge must be UTF-8")
    }
    let prefix = origin + ";"
    let suffix = ";" + serverKey
    guard
      challenge.utf8.count >= prefix.utf8.count + suffix.utf8.count,
      challenge.hasPrefix(prefix),
      challenge.hasSuffix(suffix)
    else {
      return .forbidden(
        "transaction authentication challenge is not bound to Origin and serverKey")
    }
    let nonce = challenge.dropFirst(prefix.count).dropLast(suffix.count)
    guard !nonce.contains(";") else {
      return .badRequest("authentication challenge nonce must not contain ;")
    }
    guard nonce.utf8.count >= ScsValues.nonceMinimumLength else {
      return .badRequest("authentication challenge nonce is shorter than 64 octets")
    }
    return nil
  }
}
