// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension RappScsRequest {
  internal var payload: [String: WireValue] {
    var values: [String: WireValue] = [
      "kind": .text(binding.kind.rawValue),
      "key_profile": .text(keyProfile.engineProfile.rawValue),
      "algorithm": .text(algorithm.engineAlgorithm.rawValue),
      "authentication_fingerprint": .bytes(binding.authenticationFingerprint.storedBytes),
      "certificate_fingerprint": .bytes(binding.certificateFingerprint.storedBytes),
      "digest": .bytes(digest),
    ]
    switch binding.form {
    case .challenge(let nonce):
      values["form"] = .text("challenge")
      values["nonce"] = .bytes(nonce)
    case .document:
      values["form"] = .text("document")
    case .begin(let serviceRequest, let signingInput):
      values["form"] = .text("begin")
      values["service_request"] = .bytes(serviceRequest)
      values["signing_input"] = .bytes(signingInput)
    case .executeChallenge(let nonce, let agreement):
      values["form"] = .text("execute_challenge")
      values["nonce"] = .bytes(nonce)
      values["agreement"] = .bytes(agreement.bytes)
    case .executeDocument(let agreement):
      values["form"] = .text("execute_document")
      values["agreement"] = .bytes(agreement.bytes)
    case .executeCMS(let agreement, let documentDigest):
      values["form"] = .text("execute_cms")
      values["agreement"] = .bytes(agreement.bytes)
      values["document_digest"] = .bytes(documentDigest)
    }
    return values
  }

  internal static func take(origin: String, from payload: inout [String: WireValue]) throws -> Self
  {
    guard let kind = RappScsBinding.Kind(rawValue: try takeOperationText(&payload, "kind")) else {
      throw CardOperationError.invalidField(field: "kind")
    }
    let binding = try RappScsBinding(
      origin: origin, kind: kind,
      authenticationFingerprint: fingerprint(&payload, "authentication_fingerprint"),
      certificateFingerprint: fingerprint(&payload, "certificate_fingerprint"),
      form: form(&payload))
    return try Self(
      binding: binding, keyProfile: RappCardKeyProfile(takeKeyProfile(&payload)),
      algorithm: RappSignatureAlgorithm(takeAlgorithm(&payload)),
      digest: takeOperationBytes(&payload, "digest"))
  }

  private static func fingerprint(
    _ payload: inout [String: WireValue], _ name: String
  ) throws -> RappCertificateFingerprint {
    guard let value = RappCertificateFingerprint(received: try takeOperationBytes(&payload, name))
    else { throw CardOperationError.invalidField(field: name) }
    return value
  }

  private static func form(_ payload: inout [String: WireValue]) throws -> RappScsBinding.Form {
    switch try takeOperationText(&payload, "form") {
    case "challenge":
      .challenge(nonce: try takeOperationBytes(&payload, "nonce"))
    case "document":
      .document
    case "begin":
      .begin(
        serviceRequest: try takeOperationBytes(&payload, "service_request"),
        signingInput: try takeOperationBytes(&payload, "signing_input"))
    case "execute_challenge":
      .executeChallenge(
        nonce: try takeOperationBytes(&payload, "nonce"),
        agreement: try takeOperationIdentifier(&payload, "agreement"))
    case "execute_document":
      .executeDocument(agreement: try takeOperationIdentifier(&payload, "agreement"))
    case "execute_cms":
      .executeCMS(
        agreement: try takeOperationIdentifier(&payload, "agreement"),
        documentDigest: try takeOperationBytes(&payload, "document_digest"))
    default:
      throw CardOperationError.invalidField(field: "form")
    }
  }
}
