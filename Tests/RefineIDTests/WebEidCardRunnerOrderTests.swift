// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

/// Proves that Web eID in-session checks (certificate match and retry-floor
/// probe) refuse before transmitting any PIN-bearing VERIFY APDU.
@Suite("Web eID card runner pre-VERIFY ordering")
internal struct WebEidCardRunnerOrderTests {
  // MARK: Nested Types

  private enum Fixtures {
    static let origin = "https://tara.ria.ee"
    static let challengeNonce = String(
      repeating: "B",
      count: WebEidValues.minimumChallengeNonceLength
    )
    static let sampleHash = Data("synthetic-sha384-digest-for-ordering-test-000001".utf8)
    static let syntheticPin1 = "1234"
    static let syntheticPin2 = "123456"
    static let insOffset = 1
    static let lcOffset = 4
    static let lowRetryNibble: UInt8 = 1
    static let retryWordBase: UInt16 = 0x63C0
  }

  /// Wraps a file-system card channel, recording whether any PIN-bearing
  /// VERIFY APDU (INS `0x20` with `Lc > 0`) was transmitted and answering
  /// zero-data retry probes with `remainingAttempts`.
  private final class RecordingCardChannel: CardChannel, @unchecked Sendable {
    private let backing: FileSystemCardChannel
    private let remainingAttempts: UInt8

    var changeRecord = PinChangeRecord.unreadable
    private(set) var pinVerifyCount = 0
    private(set) var changes = 0

    var readChunkLength: ReadChunkLength { .plain }

    init(files: [(FileIdentifier, Data)], remainingAttempts: UInt8) {
      backing = FileSystemCardChannel(files: files)
      self.remainingAttempts = remainingAttempts
    }

    func transmit(_ payload: Data) -> Data {
      if changeRecord != .unreadable,
        [CredentialRole.pin1, .pin2].contains(where: { role in
          payload == CommandApdu.readCredentialAttributes(role: role, references: .citizen).encoded
        })
      {
        return Data([
          FineidValues.pinChangedTagHigh, FineidValues.pinChangedTagLow,
          FineidValues.pinChangedLength,
          changeRecord == .changed
            ? FineidValues.pinChangedFlagChanged : FineidValues.pinChangedFlagUnchanged,
        ]) + backing.transmit(payload)
      }
      let bytes = [UInt8](payload)
      if bytes.count > Fixtures.insOffset,
        bytes[Fixtures.insOffset] == Iso7816Values.insChangeReferenceData
      {
        changes += 1
      }
      if bytes.count > Fixtures.insOffset, bytes[Fixtures.insOffset] == Iso7816Values.insVerify {
        let hasPinData = bytes.count > Fixtures.lcOffset && bytes[Fixtures.lcOffset] > 0
        guard hasPinData else {
          let word = Fixtures.retryWordBase | UInt16(remainingAttempts)
          return Data([
            UInt8(word >> UInt16(Iso7816Values.byteShift)),
            UInt8(word & Iso7816Values.lowByteMask),
          ])
        }
        pinVerifyCount += 1
      }
      return backing.transmit(payload)
    }
  }

  // MARK: Functions

  @Test(arguments: [PinChangeRecord.unchanged, .changed, .unreadable])
  internal func explicitActivationRechecksTheCurrentSlot(_ record: PinChangeRecord) throws {
    var certificate = try MockCardCertificate.makeCertificate()
    let date = try #require(certificate.range(of: Data("20250101000000Z".utf8)))
    certificate.replaceSubrange(date, with: Data("20260201000000Z".utf8))
    let channel = RecordingCardChannel(
      files: [(.authCertificate, certificate)], remainingAttempts: RetryCount.pristineAllowance)
    channel.changeRecord = record
    let request = CardMaintenance.ActivationRequest(
      entry: "1234567", newPin1: Fixtures.syntheticPin1, newPin2: nil,
      scheme: .presetActivationPin, needs: CardActivationNeeds(pin1: true, pin2: false))
    let report = CardMaintenance.runActivation(
      CardOperations(channel: channel), request: request, lengths: .notListed(numbering: .citizen))
    #expect(channel.pinVerifyCount == 0)
    #expect(channel.changes == (record == .unchanged ? 1 : 0))
    #expect((report?.pin1 == .success) == (record == .unchanged))
  }

  #if os(macOS)
    @Test
    internal func factoryCardRoutesToSetupWithoutStoringAnIdentity() throws {
      let certificate = try MockCardCertificate.makeCertificate()
      let channel = RecordingCardChannel(
        files: [(.authCertificate, certificate)], remainingAttempts: RetryCount.pristineAllowance)
      channel.changeRecord = .unchanged
      do {
        _ = try CardPriming.readSecuredPayload(
          operations: CardOperations(channel: channel, numbering: .citizen),
          sheet: NearFieldSheet(.setup) { _ in
            // The test observes the setup result independently of progress text.
          },
          store: { _ in Issue.record("An unactivated card must never be stored") })
        Issue.record("Expected an activation route")
      } catch CardPriming.Failure.activationRequired(_, let needs, _) {
        #expect(needs.pin1 && needs.pin2)
      }
      #expect(channel.pinVerifyCount == 0)
    }
  #endif

  #if os(macOS) && FEATURE_SCS
    @Test
    internal func cachedLeafCannotOverrideTheLiveActivationCheck() throws {
      let certificate = try MockCardCertificate.makeCertificate()
      let info = DerEncoder.sequence([
        DerEncoder.integer(0), DerEncoder.octetString(Data("XA1234567".utf8)),
      ])
      let channel = RecordingCardChannel(
        files: [(.authCertificate, certificate), (.tokenInfo, info)],
        remainingAttempts: RetryCount.pristineAllowance)
      let backend = ScsCardBackend()
      channel.changeRecord = .changed
      let first = CardOperations(channel: channel, numbering: .citizen)
      #expect(backend.resolveSessionLeaf(first, purpose: .authentication) == certificate)
      channel.changeRecord = .unchanged
      let second = CardOperations(channel: channel, numbering: .citizen)
      #expect(backend.resolveSessionLeaf(second, purpose: .authentication) == nil)
      #expect(channel.pinVerifyCount == 0)
    }
  #endif

  @Test(arguments: [false, true])
  internal func browserDiscoveryRequiresActivation(_ activated: Bool) throws {
    let certificate = try MockCardCertificate.makeCertificate()
    let channel = RecordingCardChannel(
      files: [(.signatureCertificate, certificate), (.authCertificate, certificate)],
      remainingAttempts: RetryCount.pristineAllowance
    )
    channel.changeRecord = activated ? .changed : .unchanged
    let result = WebEidCardRunner.getSigningCertificateInSession(
      CardOperations(channel: channel, numbering: .citizen), expectedIdentity: nil)
    if activated {
      guard case .success(.getSigningCertificate(let encoded, _)) = result else {
        Issue.record("Activated card should offer its signing certificate")
        return
      }
      #expect(encoded == certificate.base64EncodedString())
    } else {
      #expect(result == .failure(.certificateUnavailable))
    }
    #expect(channel.pinVerifyCount == 0)
  }

  @Test
  internal func authenticationRefusesFactoryCardBeforeVerify() throws {
    let certificate = try MockCardCertificate.makeCertificate()
    let channel = RecordingCardChannel(
      files: [(.authCertificate, certificate)], remainingAttempts: RetryCount.pristineAllowance)
    channel.changeRecord = .unchanged
    let origin = try #require(WebEidOrigin(Fixtures.origin))
    let result = WebEidCardRunner.authenticateInSession(
      CardOperations(channel: channel, numbering: .citizen),
      origin: origin,
      challengeNonce: Fixtures.challengeNonce,
      pinDigits: Fixtures.syntheticPin1,
      policy: .unpinned
    )
    #expect(result == .failure(.certificateUnavailable))
    #expect(channel.pinVerifyCount == 0)
  }

  @Test("Signing refuses wrong card certificate with zero VERIFY APDUs transmitted")
  internal func signRefusesWrongCertificateBeforeVerify() throws {
    let liveCert = try MockCardCertificate.makeCertificate(commonName: "LIVE HOLDER")
    let expectedCert = try MockCardCertificate.makeCertificate(commonName: "OTHER HOLDER")
    let channel = RecordingCardChannel(
      files: [(.signatureCertificate, liveCert)],
      remainingAttempts: RetryCount.pristineAllowance
    )
    let operations = CardOperations(channel: channel)
    let origin = try #require(WebEidOrigin(Fixtures.origin))
    let request = WebEidCommand.SignRequest(
      origin: origin,
      certificateDER: expectedCert,
      hash: Fixtures.sampleHash,
      hashFunction: .sha384,
      lang: nil
    )

    let result = WebEidCardRunner.signInSession(
      operations,
      request: request,
      pinDigits: Fixtures.syntheticPin2,
      policy: .unpinned
    )
    #expect(result == .failure(.certificateMismatch))
    #expect(channel.pinVerifyCount == 0)
  }

  @Test("Authentication refuses at retry floor with zero VERIFY APDUs transmitted")
  internal func authenticateRefusesAtRetryFloorBeforeVerify() throws {
    let liveCert = try MockCardCertificate.makeCertificate(commonName: "LIVE HOLDER")
    let channel = RecordingCardChannel(
      files: [(.authCertificate, liveCert)],
      remainingAttempts: Fixtures.lowRetryNibble
    )
    let operations = CardOperations(channel: channel)
    let origin = try #require(WebEidOrigin(Fixtures.origin))

    let result = WebEidCardRunner.authenticateInSession(
      operations,
      origin: origin,
      challengeNonce: Fixtures.challengeNonce,
      pinDigits: Fixtures.syntheticPin1,
      policy: .unpinned
    )
    guard case .failure(.retryFloorRefused(.refuseLowAttempts, let remaining)) = result else {
      Issue.record("Expected retryFloorRefused(.refuseLowAttempts)")
      return
    }
    #expect(remaining?.attemptsRemaining == Fixtures.lowRetryNibble)
    #expect(channel.pinVerifyCount == 0)
  }

  @Test("Expired or cancelled session policy aborts with zero VERIFY APDUs transmitted")
  internal func expiredOrCancelledPolicyAbortsBeforeVerify() throws {
    let liveCert = try MockCardCertificate.makeCertificate(commonName: "LIVE HOLDER")
    let channel = RecordingCardChannel(
      files: [(.authCertificate, liveCert)],
      remainingAttempts: RetryCount.pristineAllowance
    )
    let operations = CardOperations(channel: channel)
    let origin = try #require(WebEidOrigin(Fixtures.origin))
    let expiredPolicy = WebEidCardRunner.SessionPolicy(
      expectedIdentity: nil,
      expectedChipSerial: nil,
      shouldContinue: { false }
    )

    let result = WebEidCardRunner.authenticateInSession(
      operations,
      origin: origin,
      challengeNonce: Fixtures.challengeNonce,
      pinDigits: Fixtures.syntheticPin1,
      policy: expiredPolicy
    )
    #expect(result == .failure(.cardError))
    #expect(channel.pinVerifyCount == 0)
  }
}
