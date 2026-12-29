// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security

/// The stateless work of the `begin` step.
///
/// JWS verification, key agreement, and the card-signed response JWT
/// (DVV SCS specification v1.3 §2.7.2).
///
/// The manager owns only the
/// pending slot; everything else happens here.
internal enum ScsTransactionBegin {
  /// One completed begin: the compact response JWT and the agreed
  /// state the manager should hold for `execute`.
  internal struct Outcome {
    /// The signed compact response JWT.
    internal let response: String

    /// The agreed transaction awaiting `execute`.
    internal let state: ScsAgreedTransaction
  }

  /// Runs the whole begin step over already-split JWS segments.
  internal static func perform(
    segments: [String],
    origin: String,
    lifetime: ScsAgreedTransaction.Lifetime,
    backend: any ScsSigningBackend
  ) -> Result<Outcome, ScsTransactionError> {
    switch verifiedRequest(segments: segments, at: lifetime.createdAt) {
    case .failure(let error):
      return .failure(error)
    case .success(let payload):
      return agreed(
        payload: payload, serviceRequest: Data(segments.joined(separator: ".").utf8),
        origin: origin, lifetime: lifetime, backend: backend)
    }
  }

  /// Verify the original compact JWS independently at each endpoint.
  internal static func verifiedRequest(
    segments: [String], at now: Date
  ) -> Result<ScsBeginDocument, ScsTransactionError> {
    guard segments.count == ScsValues.jwsSignatureIndex + 1 else {
      return .failure(.badRequest("invalid JWS"))
    }
    let header: ScsJoseHeaderDocument
    let payload: ScsBeginDocument
    switch ScsTransactionCodec.decodeSegment(
      segments[0], as: ScsJoseHeaderDocument.self, label: "JWS header")
    {
    case .success(let decoded):
      header = decoded

    case .failure(let error):
      return .failure(error)
    }
    switch ScsTransactionCodec.decodeSegment(
      segments[1], as: ScsBeginDocument.self, label: "JWS payload")
    {
    case .success(let decoded):
      payload = decoded

    case .failure(let error):
      return .failure(error)
    }
    guard payload.version == ScsValues.version else {
      return .failure(.badRequest("unsupported transaction version"))
    }
    guard let certificate = Data(base64Encoded: payload.serverCert) else {
      return .failure(.badRequest("serverCert is not base64"))
    }
    guard let signature = Base64Url.decode(segments[ScsValues.jwsSignatureIndex]) else {
      return .failure(.badRequest("JWS signature is not base64url"))
    }
    let signingInput = Data((segments[0] + "." + segments[1]).utf8)
    if let refusal = ScsJsonWebSignature.refusal(
      algorithm: header.alg,
      certificateDer: certificate,
      signingInput: signingInput,
      signature: signature,
      at: now
    ) {
      return .failure(refusal)
    }
    return .success(payload)
  }

  /// The JWS curve is the actual leaf curve, independent of the service key.
  internal static func suite(
    for algorithm: ScsKeyAlgorithm, leaf: Data
  ) -> (algorithm: String, hash: SigningHash) {
    if algorithm == .rsa { return ("RS256", .sha256) }
    if let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
      CardKeyProfile.resolve(fromCertificate: certificate) == .ecdsaP256
    {
      return ("ES256", .sha256)
    }
    return ("ES384", .sha384)
  }

  /// The key-agreement half, after JWS verification.
  private static func agreed(
    payload: ScsBeginDocument,
    serviceRequest: Data,
    origin: String,
    lifetime: ScsAgreedTransaction.Lifetime,
    backend: any ScsSigningBackend
  ) -> Result<Outcome, ScsTransactionError> {
    let purpose: ScsSignPurpose
    switch ScsTransactionCodec.purpose(of: payload.selector?.keyusages ?? []) {
    case .success(let selected):
      purpose = selected

    case .failure(let error):
      return .failure(error)
    }
    guard let binding = backend.documentBinding else {
      return .failure(.internalError("no selected document"))
    }
    let chain = backend.certificateChain(for: purpose)
    guard let leaf = chain.first, let key = backend.keyAlgorithm(for: leaf) else {
      return .failure(.internalError("signing backend returned no end-user certificate"))
    }
    if let refusal = ScsTransactionCodec.selectorRefusal(payload, keyAlgorithm: key) {
      return .failure(refusal)
    }
    guard
      let serverKeyDer = Data(base64Encoded: payload.serverKey),
      let serverPublic = try? P256.KeyAgreement.PublicKey(derRepresentation: serverKeyDer)
    else {
      return .failure(.badRequest("serverKey is not a P-256 SPKI"))
    }
    let ephemeral = P256.KeyAgreement.PrivateKey()
    guard let shared = try? ephemeral.sharedSecretFromKeyAgreement(with: serverPublic) else {
      return .failure(.internalError("transaction key agreement failed"))
    }
    let response = ScsBeginResponseDocument(
      version: ScsValues.version,
      transaction: ephemeral.publicKey.derRepresentation.base64EncodedString(),
      chain: chain.map { $0.base64EncodedString() },
      status: "ok",
      reasonCode: ScsValues.reasonOk,
      reasonText: "Transaction started"
    )
    let state = ScsAgreedTransaction(
      key: SymmetricKey(data: shared),
      origin: origin,
      binding: binding,
      purpose: purpose,
      fingerprint: SHA256.hash(data: leaf),
      algorithm: key,
      serverKey: payload.serverKey,
      lifetime: lifetime
    )
    return signed(
      response: response, serviceRequest: serviceRequest, leaf: leaf, backend: backend, state: state
    )
  }

  /// Signs the response JWT with the card.
  private static func signed(
    response: ScsBeginResponseDocument,
    serviceRequest: Data,
    leaf: Data,
    backend: any ScsSigningBackend,
    state: ScsAgreedTransaction
  ) -> Result<Outcome, ScsTransactionError> {
    let suite = suite(for: state.algorithm, leaf: leaf)
    let header = ScsResponseHeaderDocument(
      alg: suite.algorithm,
      kid: ScsTransactionCodec.keyIdentifier(chain: response.chain),
      typ: "JWT"
    )
    let encodedHeader: String
    let encodedPayload: String
    switch ScsTransactionCodec.encodeSegment(header) {
    case .success(let encoded):
      encodedHeader = encoded

    case .failure(let error):
      return .failure(error)
    }
    switch ScsTransactionCodec.encodeSegment(response) {
    case .success(let encoded):
      encodedPayload = encoded

    case .failure(let error):
      return .failure(error)
    }
    let signingInput = encodedHeader + "." + encodedPayload
    do {
      guard state.isCurrent(on: backend) else {
        return .failure(.forbidden("selected document changed"))
      }
      let signature = try backend.sign(
        ScsSignRequest(
          operation: .beginHandshake(state.purpose, serviceRequest: serviceRequest),
          expectedLeaf: leaf, hash: suite.hash, data: Data(signingInput.utf8),
          origin: state.origin, deadline: state.lifetime.deadline)
      )
      guard state.isCurrent(on: backend) else {
        return .failure(.forbidden("selected document changed"))
      }
      return .success(
        Outcome(
          response: signingInput + "." + Base64Url.encode(signature),
          state: state
        )
      )
    } catch {
      return .failure(.wrapping(error))
    }
  }
}
