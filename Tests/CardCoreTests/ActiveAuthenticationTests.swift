// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security
import Testing

@testable import CardCore

/// Active Authentication (`EF.DG15` RSA odd-modulus checks, ISO/IEC 9796-2 DS1
/// SHA-1 and SHA-256 verification, and `INTERNAL AUTHENTICATE` round-trip).
@Suite
internal struct ActiveAuthenticationTests {
  private static let rsaEncryptionOid = DerEncoder.objectIdentifier("1.2.840.113549.1.1.1")
  private static let testChallenge = Data([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
  private static let challengeCommandHex = "0088000008010203040506070800"

  private static func generateRsa2048KeyPair() throws -> (privateKey: SecKey, pkcs1Public: Data) {
    let attributes: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeRSA,
      kSecAttrKeySizeInBits: 2_048,
    ]
    var error: Unmanaged<CFError>?
    guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
      throw CardOperationError.malformedResponse
    }
    let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
    let pkcs1 = try #require(SecKeyCopyExternalRepresentation(publicKey, &error) as Data?)
    return (privateKey, pkcs1)
  }

  private static func wrapDg15(pkcs1Public: Data) -> Data {
    let algId = DerEncoder.sequence([Self.rsaEncryptionOid, DerEncoder.null()])
    let spki = DerEncoder.sequence([algId, DerEncoder.tlv(0x03, Data([0x00]) + pkcs1Public)])
    return DerEncoder.tlv(0x6F, spki)
  }

  private static func signIso9796Ds1(
    privateKey: SecKey,
    modulusLength: Int,
    challenge: Data,
    useSha256: Bool
  ) throws -> Data {
    let digestLength = useSha256 ? SHA256.byteCount : Insecure.SHA1.byteCount
    let trailer: Data = useSha256 ? Data([0x34, 0xCC]) : Data([0xBC])
    let recoverableLength = modulusLength - 1 - digestLength - trailer.count
    let recoverableMessage = Data(repeating: 0x5A, count: recoverableLength)
    let input = recoverableMessage + challenge
    let hash: Data =
      useSha256
      ? Data(SHA256.hash(data: input))
      : Data(Insecure.SHA1.hash(data: input))
    let representative = Data([0x6A]) + recoverableMessage + hash + trailer
    var error: Unmanaged<CFError>?
    return try #require(
      SecKeyCreateDecryptedData(
        privateKey,
        .rsaEncryptionRaw,
        representative as CFData,
        &error
      ) as Data?
    )
  }

  @Test
  internal func dg15RejectsEvenRsaModulus() {
    var evenModulus = Data(repeating: 0xFF, count: 256)
    evenModulus[255] = 0xFE
    let pkcs1 = DerEncoder.sequence([
      DerEncoder.unsignedInteger(evenModulus),
      DerEncoder.integer(65_537),
    ])
    let dg15 = Self.wrapDg15(pkcs1Public: pkcs1)
    #expect(Iso9796Ds1.RsaPublicKey(dataGroup15: dg15) == nil)
  }

  @Test
  internal func activeAuthenticationVerifiesSha256AndSha1() throws {
    let (privateKey, pkcs1) = try Self.generateRsa2048KeyPair()
    let publicKey = try #require(
      Iso9796Ds1.RsaPublicKey(dataGroup15: Self.wrapDg15(pkcs1Public: pkcs1))
    )

    let sha256Sig = try Self.signIso9796Ds1(
      privateKey: privateKey,
      modulusLength: publicKey.modulus.count,
      challenge: Self.testChallenge,
      useSha256: true
    )
    let sha256Channel = ScriptedChannel([
      (Self.challengeCommandHex, sha256Sig.map { String(format: "%02X", $0) }.joined() + "9000")
    ])
    let sha256Outcome = try ActiveAuthentication.run(
      over: sha256Channel,
      publicKey: publicKey,
      challenge: Self.testChallenge
    )
    #expect(sha256Outcome == .verified(hash: .sha256, recoverableMessageLength: 221))

    let sha1Sig = try Self.signIso9796Ds1(
      privateKey: privateKey,
      modulusLength: publicKey.modulus.count,
      challenge: Self.testChallenge,
      useSha256: false
    )
    let sha1Channel = ScriptedChannel([
      (Self.challengeCommandHex, sha1Sig.map { String(format: "%02X", $0) }.joined() + "9000")
    ])
    let sha1Outcome = try ActiveAuthentication.run(
      over: sha1Channel,
      publicKey: publicKey,
      challenge: Self.testChallenge
    )
    #expect(sha1Outcome == .verified(hash: .sha1, recoverableMessageLength: 234))
  }

  @Test
  internal func activeAuthenticationRejectsTamperedSignature() throws {
    let (privateKey, pkcs1) = try Self.generateRsa2048KeyPair()
    let publicKey = try #require(
      Iso9796Ds1.RsaPublicKey(dataGroup15: Self.wrapDg15(pkcs1Public: pkcs1))
    )
    var tampered = try Self.signIso9796Ds1(
      privateKey: privateKey,
      modulusLength: publicKey.modulus.count,
      challenge: Self.testChallenge,
      useSha256: true
    )
    tampered[0] ^= 0x01
    let badChannel = ScriptedChannel([
      (Self.challengeCommandHex, tampered.map { String(format: "%02X", $0) }.joined() + "9000")
    ])
    let outcome = try ActiveAuthentication.run(
      over: badChannel,
      publicKey: publicKey,
      challenge: Self.testChallenge
    )
    if case .signatureInvalid = outcome {
      // Expected rejection.
    } else {
      Issue.record("expected signatureInvalid, got \(outcome)")
    }
  }
}
