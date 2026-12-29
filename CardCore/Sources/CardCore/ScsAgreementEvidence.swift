// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import CryptoKit
  import Foundation
  import RappEngine
  import Security

  /// Public half of a verified SCS 1.3 agreement.
  ///
  /// The phone never receives
  /// either party's private key or the shared encryption key.
  internal struct ScsAgreementEvidence: Sendable {
    private static let refused = ScsBackendFailure.policyRefused("invalid SCS agreement")

    private static let responseSegments = 2

    internal let serverKey: String
    internal let transaction: String

    internal init(
      serviceRequest: Data,
      signingInput: Data,
      purpose: ScsSignPurpose,
      leaf: Data,
      algorithm: ScsKeyAlgorithm,
      hash: SigningHash
    ) throws {
      guard let service = String(data: serviceRequest, encoding: .utf8),
        let input = String(data: signingInput, encoding: .utf8)
      else { throw Self.refused }
      let segments = service.components(separatedBy: ".")
      let response = input.components(separatedBy: ".")
      let suite = ScsTransactionBegin.suite(for: algorithm, leaf: leaf)
      guard response.count == Self.responseSegments, hash == suite.hash,
        let request = try? ScsTransactionBegin.verifiedRequest(segments: segments, at: Date())
          .get(),
        Self.knownFields(segments),
        try ScsTransactionCodec.purpose(of: request.selector?.keyusages ?? []).get() == purpose,
        ScsTransactionCodec.selectorRefusal(request, keyAlgorithm: algorithm) == nil,
        let payload =
          try? ScsTransactionCodec
          .decodeSegment(
            response[1], as: ScsBeginResponseDocument.self, label: "response"
          )
          .get(),
        Self.validKey(request.serverKey), Self.validKey(payload.transaction),
        request.serverKey != payload.transaction
      else { throw Self.refused }
      let expected = ScsBeginResponseDocument(
        version: ScsValues.version, transaction: payload.transaction,
        chain: [leaf.base64EncodedString()], status: "ok",
        reasonCode: ScsValues.reasonOk, reasonText: "Transaction started")
      let header = ScsResponseHeaderDocument(
        alg: suite.algorithm, kid: ScsTransactionCodec.keyIdentifier(chain: expected.chain),
        typ: "JWT")
      guard try ScsTransactionCodec.encodeSegment(header).get() == response[0],
        try ScsTransactionCodec.encodeSegment(expected).get() == response[1]
      else { throw Self.refused }
      serverKey = request.serverKey
      transaction = payload.transaction
    }

    private static func validKey(_ value: String) -> Bool {
      guard let der = Data(base64Encoded: value),
        let key = try? P256.KeyAgreement.PublicKey(derRepresentation: der)
      else { return false }
      return key.derRepresentation.base64EncodedString() == value
    }

    private static func knownFields(_ segments: [String]) -> Bool {
      guard let header = Base64Url.decode(segments[0]), let payload = Base64Url.decode(segments[1]),
        let jose = try? JSONSerialization.jsonObject(with: header) as? [String: String],
        let document = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
        Set(jose.keys).isSubset(of: ["alg", "typ"]), jose["typ"] == nil || jose["typ"] == "JWT",
        Set(document.keys).isSubset(of: [
          "version", "serverCert", "serverKey", "strictKeyPolicy", "selector",
        ])
      else { return false }
      if let selector = document["selector"] {
        guard let fields = selector as? [String: [String]] else { return false }
        return Set(fields.keys).isSubset(of: ["keyalgorithms", "keyusages"])
      }
      return true
    }
  }
#endif
