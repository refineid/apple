// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoKit
import Foundation
import Testing

/// The minimal detached SignedData the SCS `cms-pades` form embeds
/// (RFC 5652 section 5).
@Suite
internal struct ScsDetachedCmsTests {
  @Test
  internal func refusesADigestOfTheWrongLength() {
    let outcome = ScsDetachedCms.prepare(
      digest: Data(repeating: 0x11, count: 20),
      certificates: [ScsTestCertificate.make().der],
      hashName: "SHA256"
    )
    guard case .failure(let error) = outcome else {
      Issue.record("expected a refusal")
      return
    }
    #expect(error.code == 400)
    #expect(error.message.contains("32 bytes"))
  }

  @Test
  internal func refusesAnUnknownHashName() {
    let outcome = ScsDetachedCms.prepare(
      digest: Data(repeating: 0x11, count: 20),
      certificates: [ScsTestCertificate.make().der],
      hashName: "UNKNOWN_HASH"
    )
    guard case .failure(let error) = outcome else {
      Issue.record("expected a refusal")
      return
    }
    #expect(error.code == 400)
  }

  @Test
  internal func buildsASignedDataAroundTheSignature() throws {
    let leaf = ScsTestCertificate.make().der
    let digest = Data(repeating: 0x42, count: 32)
    let prepared = ScsDetachedCms.prepare(
      digest: digest,
      certificates: [leaf],
      hashName: "SHA256"
    )
    let cms = try prepared.get()

    // The data the card signs is the DER SET of signed attributes,
    // carrying the message digest verbatim.
    #expect(cms.signedAttributes.first == 0x31)
    #expect(cms.signedAttributes.firstRange(of: digest) != nil)

    let signature = Data(repeating: 0xEE, count: 384)
    let signedData = try cms.signedData(signature: signature, key: .rsa)
    // ContentInfo: SEQUENCE { id-signedData, [0] SignedData }.
    #expect(signedData.first == 0x30)
    let signedDataOid = DerEncoder.objectIdentifier("1.2.840.113549.1.7.2")
    #expect(signedData.firstRange(of: signedDataOid) != nil)
    // The chain and the signature ride inside.
    #expect(signedData.firstRange(of: leaf) != nil)
    #expect(signedData.firstRange(of: signature) != nil)
    // The signed attributes reappear retagged [0] IMPLICIT: same
    // content, context tag.
    let implicitAttributes =
      Data([0xA0]) + cms.signedAttributes.dropFirst()
    #expect(signedData.firstRange(of: implicitAttributes) != nil)
  }

  @Test
  internal func encodesTheEcSignatureAndBindsTheLeaf() throws {
    let signer = ScsTestCertificate.make()
    let prepared = ScsDetachedCms.prepare(
      digest: Data(repeating: 0x42, count: 32), certificates: [signer.der], hashName: "SHA256"
    )
    let cms = try prepared.get()
    let signature = try signer.key.signature(for: cms.signedAttributes)
    let encoded = try cms.signedData(signature: signature.rawRepresentation, key: .ecdsa)
    let ecdsa = DerEncoder.objectIdentifier("1.2.840.10045.4.3.2")
    #expect(encoded.firstRange(of: DerEncoder.sequence([ecdsa])) != nil)
    #expect(encoded.firstRange(of: DerEncoder.octetString(signature.derRepresentation)) != nil)
    let leafDigest = Data(SHA256.hash(data: signer.der))
    #expect(cms.signedAttributes.firstRange(of: leafDigest) != nil)
    #expect(throws: ScsBackendFailure.self) {
      try cms.signedData(signature: Data(), key: .ecdsa)
    }
  }
}
