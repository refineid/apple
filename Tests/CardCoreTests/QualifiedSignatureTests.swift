// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// The qualified-signature chain at the operations level.
///
/// VERIFY PIN2 immediately before MSE:SET naming the qualified key,
/// then PSO:HASH and PSO:CDS with the exact expected length. Vectors
/// follow FINEID S1 v4.2 §3.5-3.8.
@Suite
internal struct QualifiedSignatureTests {
  @Test
  internal func revokedSelectionStopsAfterHashBeforeQualifiedSignature() throws {
    let algorithm = SigningAlgorithm(hash: .sha384, scheme: .ecdsa)
    let digest = FineidTestVector.sha384Digest
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (
          .command(.selectSigningEnvironment(algorithm: algorithm, key: .qualifiedSignature)),
          .status(.success)
        ),
        (.command(.loadExternalHash(digest)), .status(.success)),
      ])
    let operations = CardOperations(channel: channel)
    #expect(throws: CancellationError.self) {
      try operations.computeQualifiedSignature(
        overDigest: digest, algorithm: algorithm, expectedSignatureLength: nil,
        mayTransmit: { false })
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func revokedSelectionStopsAfterDiscoveryBeforePin2Verification() throws {
    let channel = try TypedScriptedChannel(activated: .citizen)
    let operations = CardOperations(channel: channel)
    guard let pin = Pin2(digits: FineidTestVector.Entry.changedPin2.rawValue) else {
      Issue.record("Invalid synthetic entry")
      return
    }
    do {
      try operations.verifyPin2(pin.consumeForSingleTransmission()) { false }
      Issue.record("Cancelled credential was accepted")
    } catch is CancellationError {
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func qualifiedChainVerifiesPin2ThenSigns() throws {
    let digest = FineidTestVector.sha384Digest
    let signature = FineidTestVector.p384Signature
    let exactLength = try #require(ExpectedResponseLength(count: signature.count))
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (.verify(.citizenPin2, .changedPin2), .status(.success)),
        (
          .command(
            .selectSigningEnvironment(
              algorithm: SigningAlgorithm(hash: .sha384, scheme: .ecdsa), key: .qualifiedSignature)),
          .status(.success)
        ),
        (.command(.loadExternalHash(digest)), .status(.success)),
        (
          .command(.computeSignatureOverLoadedHash(exactLength: exactLength)),
          ResponseApdu(payload: signature, statusWord: .success)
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
      algorithm: SigningAlgorithm(hash: .sha384, scheme: .ecdsa),
      expectedSignatureLength: exactLength
    )
    #expect(raw == signature)
    #expect(channel.isExhausted)
  }

  @Test
  internal func qualifiedChainRefusesWithoutTheKey() throws {
    // A card that refuses MSE:SET for the qualified key (for example a
    // profile without the slot) surfaces the refusal as signRejected
    // before any PSO command is sent.
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (
          .command(
            .selectSigningEnvironment(
              algorithm: SigningAlgorithm(hash: .sha384, scheme: .ecdsa), key: .qualifiedSignature)),
          .status(.referenceDataNotFound)
        )
      ])
    let operations = CardOperations(channel: channel)
    do {
      _ = try operations.computeQualifiedSignature(
        overDigest: FineidTestVector.sha384Digest,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .ecdsa),
        expectedSignatureLength: ExpectedResponseLength(count: FineidTestVector.p384Signature.count)
      )
      Issue.record("expected signRejected")
    } catch let error as CardOperationError {
      #expect(error == .signRejected(.referenceDataNotFound))
    } catch {
      Issue.record("unexpected error type")
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func rsa2048QualifiedSignatureUsesTheFullShortResponse() throws {
    let digest = FineidTestVector.sha384Digest
    let signature = FineidTestVector.rsa2048Signature
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (
          .command(
            .selectSigningEnvironment(
              algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
              key: .qualifiedSignature)), .status(.success)
        ),
        (.command(.loadExternalHash(digest)), .status(.success)),
        (
          .command(.computeSignatureOverLoadedHash()),
          ResponseApdu(payload: signature, statusWord: .success)
        ),
      ])
    let exactLength = try #require(
      ExpectedResponseLength(count: FineidTestVector.rsa2048Signature.count))

    let raw = try CardOperations(channel: channel)
      .computeQualifiedSignature(
        overDigest: digest,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
        expectedSignatureLength: exactLength
      )

    #expect(raw == signature)
    #expect(channel.isExhausted)
  }

  @Test
  internal func rsa3072QualifiedSignatureJoinsTheFullContinuation() throws {
    let digest = FineidTestVector.sha384Digest
    let firstSignaturePart = FineidTestVector.rsa2048Signature
    let secondSignaturePart = FineidTestVector.continuation
    let channel = try TypedScriptedChannel(
      activated: .citizen,
      [
        (
          .command(
            .selectSigningEnvironment(
              algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
              key: .qualifiedSignature)), .status(.success)
        ),
        (.command(.loadExternalHash(digest)), .status(.success)),
        (
          .command(.computeSignatureOverLoadedHash()),
          ResponseApdu(
            payload: firstSignaturePart,
            statusWord: .responseAvailable(count: FineidTestVector.continuationLength))
        ),
        (
          .command(.getResponse(announcedCount: FineidTestVector.continuationLength)),
          ResponseApdu(payload: secondSignaturePart, statusWord: .success)
        ),
      ])

    let signature = try CardOperations(channel: channel)
      .computeQualifiedSignature(
        overDigest: digest,
        algorithm: SigningAlgorithm(hash: .sha384, scheme: .rsaPkcs1),
        expectedSignatureLength: nil
      )

    #expect(signature == firstSignaturePart + secondSignaturePart)
    #expect(channel.isExhausted)
  }
}
