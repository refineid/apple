// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoKit
import Foundation
import Testing

@testable import RappEngine

/// Synthetic evidence from the section 9.5 operation corpus.
///
/// The JOSE segments exercise wire syntax and confer no authority on a service.
internal struct ScsFixture {
  private static let nonceRepetitions = 4
  private static let service = Data("eyJhbGciOiJFUzI1NiJ9.e30.c2FtcGxl".utf8)
  private static let nonce = Data(
    String(repeating: " synthetic nonce", count: nonceRepetitions).utf8)
  private static let document = Data("synthetic document".utf8)
  private let inputs: OperationInputs
  private let authentication: RappCertificateFingerprint
  private let signing: RappCertificateFingerprint
  internal let agreement: RappOperationIdentifier

  internal init(_ inputs: OperationInputs) throws {
    self.inputs = inputs
    authentication = try #require(
      RappCertificateFingerprint(certificate: Data(hex: inputs.certificateDer)))
    signing = try #require(
      RappCertificateFingerprint(certificate: Data("synthetic qualified leaf".utf8)))
    agreement = try RappOperationIdentifier(hex: inputs.operationIdentifierResult)
  }

  internal func binding(_ kind: RappScsBinding.Kind, _ form: RappScsBinding.Form)
    -> RappScsBinding
  {
    RappScsBinding(
      origin: inputs.origin, kind: kind, authenticationFingerprint: authentication,
      certificateFingerprint: kind == .authentication ? authentication : signing, form: form)
  }

  internal func requests() throws -> [String: RappScsRequest] {
    let attributes = QualifiedDocumentCms.signedAttributes(
      byteRangeDigest: Data(SHA384.hash(data: Self.document)),
      signerCertificate: Data("synthetic qualified leaf".utf8))
    let challenge = Data((inputs.origin + ";").utf8) + Self.nonce
    return [
      "challenge": RappScsRequest(
        binding: binding(.authentication, .challenge(nonce: Self.nonce)),
        keyProfile: .rsa3072, algorithm: .rsaPkcs1Sha512,
        digest: Data(SHA512.hash(data: challenge))),
      "document": RappScsRequest(
        binding: binding(.signature, .document), keyProfile: .rsa3072,
        algorithm: .rsaPkcs1Sha384, digest: try Data(hex: inputs.digestSha384)),
      "execute-challenge": RappScsRequest(
        binding: binding(
          .authentication, .executeChallenge(nonce: Self.nonce, agreement: agreement)),
        keyProfile: .ecdsaP256, algorithm: .ecdsaSha256,
        digest: Data(SHA256.hash(data: challenge + Data(";syntheticKey".utf8)))),
      "execute-document": RappScsRequest(
        binding: binding(.signature, .executeDocument(agreement: agreement)),
        keyProfile: .ecdsaP384, algorithm: .ecdsaSha512,
        digest: Data(SHA512.hash(data: Self.document))),
      "execute-cms": RappScsRequest(
        binding: binding(
          .signature,
          .executeCMS(agreement: agreement, documentDigest: Data(SHA384.hash(data: Self.document)))),
        keyProfile: .ecdsaP384, algorithm: .ecdsaSha384,
        digest: Data(SHA384.hash(data: attributes))),
    ].merging(begins()) { first, _ in first }
  }

  private func begins() -> [String: RappScsRequest] {
    let es256 = Data("eyJhbGciOiJFUzI1NiJ9.e30".utf8)
    let es384 = Data("eyJhbGciOiJFUzM4NCJ9.e30".utf8)
    let rs256 = Data("eyJhbGciOiJSUzI1NiJ9.e30".utf8)
    return [
      "begin-authentication": RappScsRequest(
        binding: binding(
          .authentication, .begin(serviceRequest: Self.service, signingInput: es256)),
        keyProfile: .ecdsaP256, algorithm: .ecdsaSha256, digest: Data(SHA256.hash(data: es256))),
      "begin-signature": RappScsRequest(
        binding: binding(.signature, .begin(serviceRequest: Self.service, signingInput: es384)),
        keyProfile: .ecdsaP384, algorithm: .ecdsaSha384, digest: Data(SHA384.hash(data: es384))),
      "begin-rsa": RappScsRequest(
        binding: binding(
          .authentication, .begin(serviceRequest: Self.service, signingInput: rs256)),
        keyProfile: .rsa2048, algorithm: .rsaPkcs1Sha256, digest: Data(SHA256.hash(data: rs256))),
    ]
  }
}
