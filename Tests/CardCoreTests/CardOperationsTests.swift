// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct CardOperationsTests {
  @Test
  internal func selectCardApplicationSucceeds() throws {
    let channel = TypedScriptedChannel(exchanges: [
      (.selectApplication(.fineidApplication), .selectedFile)
    ])
    try CardOperations(channel: channel).selectCardApplication()
    #expect(channel.isExhausted)
  }

  @Test
  internal func unsupportedCardRejectsTheSelect() {
    let applications: [ApplicationIdentifier] = [
      .fineidApplication, .estonian2018Application, .estonian2018V2Application,
    ]
    let channel = TypedScriptedChannel(
      exchanges: applications.map { application in
        (.selectApplication(application), .status(.fileNotFound))
      })
    #expect(throws: CardOperationError.selectRejected(.fileNotFound)) {
      try CardOperations(channel: channel).selectCardApplication()
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func readElementaryFileRunsTheFullChain() throws {
    let content = EstonianEidTestFixture.objectDirectory()
    let channel = try TypedScriptedChannel(file: .objectDirectory, contents: content)
    let read = try CardOperations(channel: channel)
      .readElementaryFile(.objectDirectory, expectedLength: nil)
    #expect(read == content)
    #expect(channel.isExhausted)
  }

  @Test
  internal func citizenSetupDefersPukUntilRecoveryOrExplicitStatus() throws {
    let channel = try TypedScriptedChannel(citizenProbes: .activatedNearField)
    let card = CardOperations(channel: channel)
    _ = try card.probeRetryCounter(role: .pin1)
    _ = try card.probeRetryCounter(role: .pin2)
    let setup = try card.setupCredentialReport()
    #expect(setup.puk == .noInformation)
    #expect(setup.retryState == nil)
    #expect(card.probedRetryCounter(role: .puk) == nil)
    #expect(!channel.isExhausted)
    let status = try card.probeCredentials()
    #expect(status.retryState != nil)
    #expect(try card.setupCredentialReport().puk == status.puk)
    #expect(channel.isExhausted)
  }

  @Test(arguments: [
    VirtualIDCard.Scenario.pin1RecoveryReader, .pin2RecoveryReader,
  ])
  internal func lowCitizenPinStillChecksRecoveryDuringSetup(
    _ scenario: VirtualIDCard.Scenario
  ) throws {
    let channel = try TypedScriptedChannel(citizenProbes: scenario)
    let card = CardOperations(channel: channel)
    _ = try card.probeRetryCounter(role: .pin1)
    _ = try card.probeRetryCounter(role: .pin2)
    #expect(try card.setupCredentialReport().retryState != nil)
    #expect(channel.isExhausted)
  }

  @Test
  internal func probeReportReadsAllThreeCredentials() throws {
    let pristine = try #require(RetryCount(attemptsRemaining: RetryCount.pristineAllowance))
    let channel = try TypedScriptedChannel(citizenProbes: .activatedNearField)
    let report = try CardOperations(channel: channel).probeCredentials()
    #expect(report.pin1 == .remaining(pristine))
    #expect(report.pin2 == .remaining(pristine))
    #expect(report.puk == .remaining(pristine))
    let state = try #require(report.retryState)
    #expect(state.pin1 == pristine)
    #expect(state.pin2 == pristine)
    #expect(state.puk == pristine)
    #expect(channel.isExhausted)
  }

  @Test
  internal func previousVerificationCannotMaskANewCounterRefusal() throws {
    let card = VirtualIDCard.Scenario.activatedNearField.snapshot.card
    let query = CommandApdu.readRetryCounter(role: .pin1, references: .citizen)
    let channel = TypedScriptedChannel(exchanges: [
      (query, .status(.success)),
      (query, .status(.authenticationBlocked)),
      (.readCredentialAttributes(role: .pin1, references: .citizen), .pinChangeRecord(card.pin1)),
      (.readCredentialAttributes(role: .pin2, references: .citizen), .pinChangeRecord(card.pin2)),
    ])
    let operations = CardOperations(channel: channel)
    #expect(try operations.probeRetryCounter(role: .pin1) == .verified)
    #expect(try operations.liveAuthenticationStatus() == .locked)
    #expect(operations.probedRetryCounter(role: .pin1) == .locked)
    #expect(channel.isExhausted)
  }

  @Test
  internal func probeClassifiesTerminalStates() throws {
    let channel = TypedScriptedChannel(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .status(.authenticationBlocked)),
      (.readRetryCounter(role: .pin2, references: .citizen), .status(.success)),
      (
        .readCredentialAttributes(role: .puk, references: .citizen),
        .status(.referenceDataInvalidated)
      ),
    ])
    let operations = CardOperations(channel: channel)
    #expect(try operations.probeRetryCounter(role: .pin1) == .locked)
    #expect(try operations.probeRetryCounter(role: .pin2) == .verified)
    #expect(try operations.probeRetryCounter(role: .puk) == .invalidated)
    #expect(channel.isExhausted)
  }

  @Test
  internal func pukProbeRunsTheGetResponseContinuation() throws {
    let card = VirtualIDCard.Scenario.activatedNearField.snapshot.card
    let remaining = try #require(RetryCount(attemptsRemaining: card.puk.attemptsRemaining))
    let reply = ResponseApdu.pukAttributes(remaining)
    let available = try #require(UInt8(exactly: reply.payload.count))
    let query = CommandApdu.readCredentialAttributes(role: .puk, references: .citizen)
    let channel = TypedScriptedChannel(exchanges: [
      (query, .status(.responseAvailable(count: available))),
      (.getResponse(announcedCount: available), reply),
    ])
    let outcome = try CardOperations(channel: channel).probeRetryCounter(role: .puk)
    #expect(outcome == .remaining(remaining))
    #expect(channel.isExhausted)
  }

  @Test
  internal func pukAttributesWithoutCounterMeanNoInformation() throws {
    let card = VirtualIDCard.Scenario.activatedNearField.snapshot.card
    let channel = TypedScriptedChannel(exchanges: [
      (.readCredentialAttributes(role: .puk, references: .citizen), .pinChangeRecord(card.puk))
    ])
    let outcome = try CardOperations(channel: channel).probeRetryCounter(role: .puk)
    #expect(outcome == .noInformation)
    #expect(channel.isExhausted)
  }

  @Test
  internal func readChipSerialParsesTheTokenInfoFile() throws {
    // A non-printable serial must keep its leading zero in the hexadecimal rendering.
    let binary = DerEncoder.octetString(Data([.zero, .max]))
    let tokenInfo = DerEncoder.sequence([TokenInfoFixture.version, binary])
    let channel = try TypedScriptedChannel(file: .tokenInfo, contents: tokenInfo)
    let expected = try #require(ChipSerial(value: "00FF"))
    #expect(try CardOperations(channel: channel).readChipSerial() == expected)
    #expect(channel.isExhausted)
  }

  @Test
  internal func readChipSerialDecodesPrintableAscii() throws {
    let fixture = try TokenInfoFixture()
    let channel = try TypedScriptedChannel(file: .tokenInfo, contents: fixture.minimal)
    #expect(try CardOperations(channel: channel).readChipSerial() == fixture.chip)
    #expect(channel.isExhausted)
  }

  @Test
  internal func malformedTokenInfoFailsTyped() throws {
    let missingSerial = DerEncoder.sequence([TokenInfoFixture.version])
    let channel = try TypedScriptedChannel(file: .tokenInfo, contents: missingSerial)
    #expect(throws: CardOperationError.tokenInfoMalformed) {
      _ = try CardOperations(channel: channel).readChipSerial()
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func verifiedAuthenticationCanStillStopAfterLoadingTheDigest() throws {
    let card = VirtualIDCard.Scenario.activatedNearField.snapshot.card
    let algorithm = SigningAlgorithm(hash: .sha256, scheme: .rsaPss)
    let digest = Data(repeating: UInt8(ascii: "D"), count: algorithm.hash.digestByteCount)
    let channel = TypedScriptedChannel(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .status(.success)),
      (.readCredentialAttributes(role: .pin1, references: .citizen), .pinChangeRecord(card.pin1)),
      (.readCredentialAttributes(role: .pin2, references: .citizen), .pinChangeRecord(card.pin2)),
      (.selectSigningEnvironment(algorithm: algorithm, key: .authentication), .status(.success)),
      (.loadExternalHash(digest), .status(.success)),
    ])
    #expect(throws: CancellationError.self) {
      _ = try CardOperations(channel: channel).computeAuthenticationSignature(
        overDigest: digest, algorithm: algorithm, expectedSignatureLength: nil,
        mayTransmit: { false })
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func rsa3072SignatureJoinsTheFullSyntheticContinuation() throws {
    let card = VirtualIDCard.Scenario.activatedNearField.snapshot.card
    let algorithm = SigningAlgorithm(hash: .sha256, scheme: .rsaPss)
    let digest = Data(repeating: UInt8(ascii: "D"), count: algorithm.hash.digestByteCount)
    let profile = CardKeyProfile.rsa3072
    let first = Data(repeating: UInt8(ascii: "A"), count: ResponseApdu.maximumPayloadLength)
    let second = Data(repeating: UInt8(ascii: "B"), count: profile.rawSignatureLength - first.count)
    let available = try #require(UInt8(exactly: second.count))
    let channel = try TypedScriptedChannel(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .pinStatus(card.pin1)),
      (.readCredentialAttributes(role: .pin1, references: .citizen), .pinChangeRecord(card.pin1)),
      (.readCredentialAttributes(role: .pin2, references: .citizen), .pinChangeRecord(card.pin2)),
      (.selectSigningEnvironment(algorithm: algorithm, key: .authentication), .status(.success)),
      (.loadExternalHash(digest), .status(.success)),
      (
        .computeSignatureOverLoadedHash(),
        ResponseApdu(payload: first, statusWord: .responseAvailable(count: available))
      ),
      (
        .getResponse(announcedCount: available), ResponseApdu(payload: second, statusWord: .success)
      ),
    ])
    let signature = try CardOperations(channel: channel)
      .computeAuthenticationSignature(
        overDigest: digest, algorithm: algorithm,
        expectedSignatureLength: profile.expectedSignatureLength)
    #expect(signature == first + second)
    #expect(signature.count == profile.rawSignatureLength)
    #expect(channel.isExhausted)
  }
}
