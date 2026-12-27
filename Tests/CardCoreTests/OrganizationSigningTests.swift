// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// The organization card's sign chain at the operations level: MSE:SET
/// DST exactly as on the citizen card, then the host digest inline in
/// PSO:CDS's data field - no PSO:HASH exists for an external hash there
/// (Idemia organizational cards specification §6.6.2.3).
@Suite
internal struct OrganizationSigningTests {
  @Test
  internal func qualifiedChainCarriesTheDigestInsidePsoCds() throws {
    let digest = FineidTestVector.sha256Digest
    let firstSignaturePart = FineidTestVector.rsa2048Signature
    let secondSignaturePart = FineidTestVector.continuation
    // PIN2 verification resolves the numbering; the sign chain then
    // reuses it without a probe of its own. The qualified key is
    // local to DF.ESIGN, so its reference carries the local bit
    // (IAS-ECC v1.0.1 §4.4): 84 01 82. RSA-3072 answers 384 bytes
    // through the usual GET RESPONSE continuation.
    let channel = try TypedScriptedChannel(
      activated: .organization,
      [
        (.verify(.organizationPinSig, .changedPin2), .status(.success)),
        (
          .command(
            .selectSigningEnvironment(
              algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
              keyReference: FineidTestVector.localQualifiedKey)), .status(.success)
        ),
        (
          .command(.computeSignature(overDigest: digest)),
          ResponseApdu(
            payload: firstSignaturePart,
            statusWord: .responseAvailable(count: FineidTestVector.continuationLength))
        ),
        (
          .command(.getResponse(announcedCount: FineidTestVector.continuationLength)),
          ResponseApdu(payload: secondSignaturePart, statusWord: .success)
        ),
      ])
    let operations = CardOperations(channel: channel)
    guard let pin = Pin2(digits: FineidTestVector.Entry.changedPin2.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    try operations.verifyPin2(pin.consumeForSingleTransmission())

    let raw = try operations.computeQualifiedSignature(
      overDigest: digest,
      algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
      expectedSignatureLength: nil
    )

    #expect(raw == firstSignaturePart + secondSignaturePart)
    #expect(channel.isExhausted)
  }

  @Test
  internal func citizenChainIsUnchangedWhenResolutionSaysCitizen() throws {
    let digest = FineidTestVector.sha256Digest
    let signature = FineidTestVector.rsa2048Signature
    // A session resolved as citizen keeps the historical PSO:HASH +
    // empty PSO:CDS sequence byte for byte.
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.verify(.citizenPin1, .sixDigits), .status(.success)),
        (
          .command(
            .selectSigningEnvironment(
              algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1), key: .authentication)),
          .status(.success)
        ),
        (.command(.loadExternalHash(digest)), .status(.success)),
        (
          .command(.computeSignatureOverLoadedHash()),
          ResponseApdu(payload: signature, statusWord: .success)
        ),
      ])
    let operations = CardOperations(channel: channel)
    guard let pin = Pin1(digits: FineidTestVector.Entry.sixDigits.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    try operations.verifyPin1(pin.consumeForSingleTransmission())

    let raw = try operations.computeAuthenticationSignature(
      overDigest: digest,
      algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
      expectedSignatureLength: nil
    )

    #expect(raw == signature)
    #expect(channel.isExhausted)
  }

  @Test
  internal func aPin2ChannelSignsInEsignWithNoProbeAndNoVerify() throws {
    // PACE with PIN 2 counts as PIN 2 verified and resolves the
    // organization numbering, so the chain is DF.ESIGN by name from the
    // main file, MSE:SET under the local qualified key reference 82, and
    // one PSO:CDS with the digest inline -- no VERIFY of either form,
    // which the card refuses inside such a channel.
    let digest = FineidTestVector.sha256Digest
    let signature = FineidTestVector.rsa2048Signature
    let channel = TypedScriptedChannel(exchanges: [
      (.selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1), .selectedFile),
      (.selectApplication(.esignDirectory), .selectedFile),
      (
        .selectSigningEnvironment(
          algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
          keyReference: FineidTestVector.localQualifiedKey), .status(.success)
      ),
      (
        .computeSignature(overDigest: digest),
        ResponseApdu(payload: signature, statusWord: .success)
      ),
    ])
    let operations = CardOperations(channel: channel, openedWith: .pin2)
    try operations.selectEsignDirectory()
    let raw = try operations.computeQualifiedSignature(
      overDigest: digest,
      algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
      expectedSignatureLength: nil
    )
    #expect(raw == signature)
    #expect(channel.isExhausted)
    #expect(operations.channelPin == .pin2)
  }

  @Test
  internal func aPin1ChannelSignsWithTheDigestInlineAndNoVerify() throws {
    let digest = FineidTestVector.sha256Digest
    let signature = FineidTestVector.rsa2048Signature
    let channel = TypedScriptedChannel(exchanges: [
      (
        .selectSigningEnvironment(
          algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1), key: .authentication),
        .status(.success)
      ),
      (
        .computeSignature(overDigest: digest),
        ResponseApdu(payload: signature, statusWord: .success)
      ),
    ])
    let operations = CardOperations(channel: channel, openedWith: .pin1)
    let raw = try operations.computeAuthenticationSignature(
      overDigest: digest,
      algorithm: SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1),
      expectedSignatureLength: nil
    )
    #expect(raw == signature)
    #expect(channel.isExhausted)
  }
}
