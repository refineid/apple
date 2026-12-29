// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import CryptoKit
  import Foundation
  import Security
  import Testing

  @testable import RefineIDTestHost

  /// The app's certificate profile must select one exact PDF-signing request.
  @Suite
  internal struct CardKeyProfileDocumentTests {
    @Test
    internal func p384SelectsEcdsaSha384() throws {
      let digest = Data(SHA384.hash(data: Data("document".utf8)))
      let request = try #require(
        CardKeyProfile.ecdsaP384.qualifiedDocumentRequest(digest: digest)
      )

      #expect(request.algorithm == SigningAlgorithm(hash: .sha384, scheme: .ecdsa))
      #expect(request.digest == digest)
      #expect(request.expectedSignatureLength?.count == SignatureFixture.p384.signatureBytes)
      #expect(request.rawSignatureLength == SignatureFixture.p384.signatureBytes)
      #expect(request.verifyAlgorithm == .ecdsaSignatureDigestX962SHA384)
    }

    @Test
    internal func rsa3072SelectsPkcs1Sha384() throws {
      let digest = Data(SHA384.hash(data: Data("document".utf8)))
      let request = try #require(
        CardKeyProfile.rsa3072.qualifiedDocumentRequest(digest: digest)
      )

      #expect(
        request.algorithm
          == SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1)
      )
      #expect(request.digest == digest)
      #expect(request.expectedSignatureLength == nil)
      #expect(request.rawSignatureLength == SignatureFixture.rsa3072.signatureBytes)
      #expect(request.verifyAlgorithm == .rsaSignatureDigestPKCS1v15SHA384)
    }

    @Test
    internal func rsa2048SelectsPkcs1Sha384() throws {
      let digest = Data(SHA384.hash(data: Data("document".utf8)))
      let request = try #require(
        CardKeyProfile.rsa2048.qualifiedDocumentRequest(digest: digest)
      )

      #expect(
        request.algorithm
          == SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1)
      )
      #expect(request.digest == digest)
      #expect(request.expectedSignatureLength?.count == SignatureFixture.rsa2048.signatureBytes)
      #expect(request.rawSignatureLength == SignatureFixture.rsa2048.signatureBytes)
      #expect(request.verifyAlgorithm == .rsaSignatureDigestPKCS1v15SHA384)
    }
  }

#endif
