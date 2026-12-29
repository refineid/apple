// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Routes one assembled SCS request to its handler and builds the
/// full HTTP response bytes.
///
/// The surface is the DVV SCS specification v1.3: `GET /version`,
/// `POST /sign` (`application/json` or `application/jwt`), and CORS
/// preflights on those two paths. Non-`https://` `Origin` headers are
/// refused before any card or transaction work (v1.3 §2.1).
public enum ScsDispatcher {
  /// The one TCP port the specification names (v1.3 §2.2), for the
  /// platform listener to bind.
  public static let port = ScsValues.port

  /// Dispatches one request and answers the response bytes.
  public static func dispatch(
    request: ScsHttpRequest,
    body: Data,
    backend: any ScsSigningBackend,
    transactions: ScsTransactionManager
  ) -> Data {
    if let required = backend.requiredOrigin, request.origin != required {
      return ScsHttpResponse.text(
        status: ScsValues.httpForbidden, body: "Forbidden", origin: nil)
    }
    if let origin = request.origin,
      let refusal = ScsOriginPolicy.refusal(forPresentOrigin: origin)
    {
      if request.method == "POST", request.path == "/sign" {
        return signError(
          reasonCode: ScsValues.reasonForbidden,
          reasonText: "Forbidden: " + refusal,
          origin: nil
        )
      }
      return ScsHttpResponse.text(
        status: ScsValues.httpForbidden,
        body: "Forbidden: " + refusal,
        origin: nil
      )
    }
    switch (request.method, request.path) {
    case ("OPTIONS", "/version"), ("OPTIONS", "/sign"):
      return ScsHttpResponse.preflight(origin: request.origin)

    case ("GET", "/version"):
      return ScsHttpResponse.json(
        status: ScsValues.httpOk,
        body: Self.encoded(ScsVersionDocument.current),
        origin: request.origin
      )

    case ("POST", "/sign"):
      return sign(request: request, body: body, backend: backend, transactions: transactions)

    default:
      return ScsHttpResponse.text(
        status: ScsValues.httpNotFound, body: "Not Found", origin: request.origin)
    }
  }

  /// Answer returned when a second `POST /sign` arrives while one is
  /// already awaiting holder approval or card execution.
  public static func busySignResponse(origin: String?) -> Data {
    signError(
      reasonCode: ScsValues.reasonForbidden,
      reasonText: "Forbidden: another signature request is already active",
      origin: origin
    )
  }

  private static func encoded<Document: Encodable>(_ document: Document) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(document) else {
      return Data()
    }
    return data
  }

  private static func signError(
    reasonCode: Int,
    reasonText: String,
    origin: String?
  ) -> Data {
    ScsHttpResponse.json(
      status: ScsValues.httpOk,
      body: Self.encoded(
        ScsSignResponseDocument.failed(reasonCode: reasonCode, reasonText: reasonText)),
      origin: origin
    )
  }

  private static func sign(
    request: ScsHttpRequest,
    body: Data,
    backend: any ScsSigningBackend,
    transactions: ScsTransactionManager
  ) -> Data {
    switch request.contentTypeEssence {
    case "application/jwt":
      return signTransaction(
        request: request, body: body, backend: backend, transactions: transactions)

    case "application/json":
      guard
        let document = try? JSONDecoder().decode(ScsSignRequestDocument.self, from: body)
      else {
        return signError(
          reasonCode: ScsValues.reasonBadRequest,
          reasonText: "Bad request: invalid JSON",
          origin: request.origin
        )
      }
      return signJson(document: document, origin: request.origin, backend: backend)

    default:
      return signError(
        reasonCode: ScsValues.reasonBadRequest,
        reasonText: "Bad request: Content-Type must be application/json or application/jwt",
        origin: request.origin
      )
    }
  }

  private static func signTransaction(
    request: ScsHttpRequest,
    body: Data,
    backend: any ScsSigningBackend,
    transactions: ScsTransactionManager
  ) -> Data {
    let separators = body.count { byte in byte == UInt8(ascii: ".") }
    let outcome: Result<String, ScsTransactionError>
    switch separators {
    case ScsValues.jwsSegmentCount - 1:
      outcome = transactions.begin(
        compactJws: body, origin: request.origin, at: Date(), backend: backend)

    case ScsValues.jweSegmentCount - 1:
      outcome = transactions.execute(
        compactJwe: body, origin: request.origin, backend: backend)

    default:
      return signError(
        reasonCode: ScsValues.reasonBadRequest,
        reasonText: "Bad request: JWT body is not compact JWS or JWE",
        origin: request.origin
      )
    }
    switch outcome {
    case .success(let compact):
      return ScsHttpResponse.jwt(compact, origin: request.origin)

    case .failure(let error):
      return signError(
        reasonCode: error.code, reasonText: error.message, origin: request.origin)
    }
  }

  private static func signJson(
    document: ScsSignRequestDocument,
    origin: String?,
    backend: any ScsSigningBackend
  ) -> Data {
    guard let raw = Data(base64Encoded: document.content) else {
      return signError(
        reasonCode: ScsValues.reasonBadRequest,
        reasonText: "Bad request: content not base64",
        origin: origin
      )
    }
    if document.contentType == "digest" {
      return signError(
        reasonCode: ScsValues.reasonNotImplemented,
        reasonText: "Not Implemented: the card hashes content itself; use contentType \"data\"",
        origin: origin
      )
    }
    guard document.contentType == "data" else {
      return signError(
        reasonCode: ScsValues.reasonBadRequest,
        reasonText: "Bad request: unsupported contentType",
        origin: origin
      )
    }
    guard document.signatureType ?? "signature" == "signature",
      let hash = ScsKeyAlgorithm.hash(named: document.hashAlgorithm ?? "SHA256"),
      hash != .sha1
    else {
      return signError(
        reasonCode: ScsValues.reasonNotImplemented,
        reasonText: "Unsupported JSON signature type or hash", origin: origin)
    }
    let purpose: ScsSignPurpose
    switch ScsTransactionCodec.purpose(of: document.selector?.keyusages ?? []) {
    case .success(let selected):
      purpose = selected
    case .failure(let error):
      return signError(reasonCode: error.code, reasonText: error.message, origin: origin)
    }
    if purpose == .authentication,
      let refusal = ScsAuthenticationChallenge.refusal(content: raw, origin: origin)
    {
      return signError(
        reasonCode: ScsValues.reasonForbidden,
        reasonText: "Forbidden: " + refusal,
        origin: origin
      )
    }
    return signedResponse(backend: backend, purpose: purpose, raw: raw, origin: origin, hash: hash)
  }

  private static func signedResponse(
    backend: any ScsSigningBackend,
    purpose: ScsSignPurpose,
    raw: Data,
    origin: String?,
    hash: SigningHash
  ) -> Data {
    do {
      guard let binding = backend.documentBinding else {
        throw ScsBackendFailure.signingUnavailable("no selected document")
      }
      let chain = backend.certificateChain(for: purpose)
      guard let leaf = chain.first,
        let algorithm = backend.keyAlgorithm(for: leaf), backend.documentBinding == binding
      else {
        throw ScsBackendFailure.signingUnavailable("no selected document")
      }
      let signature = try backend.sign(
        ScsSignRequest(
          operation: purpose == .authentication
            ? .authenticationChallenge(serverKey: nil) : .document(serverKey: nil),
          expectedLeaf: leaf, hash: hash, data: raw, origin: origin, deadline: .distantFuture))
      guard binding == backend.documentBinding else {
        throw ScsBackendFailure.signingUnavailable("selected document unavailable")
      }
      let response = ScsSignResponseDocument.ok(
        signature: signature.base64EncodedString(),
        signatureAlgorithm: algorithm.scsName(hash: hash),
        chain: chain.map { certificate in
          certificate.base64EncodedString()
        }
      )
      return ScsHttpResponse.json(
        status: ScsValues.httpOk, body: Self.encoded(response), origin: origin)
    } catch {
      let wrapped = ScsTransactionError.wrapping(error)
      return signError(
        reasonCode: wrapped.code, reasonText: wrapped.message, origin: origin)
    }
  }
}
