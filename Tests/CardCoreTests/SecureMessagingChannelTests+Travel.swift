// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import CardCore

extension SecureMessagingChannelTests {
  /// The app has already checked activation and identified the physical chip.
  ///
  /// Read the authentication leaf on this channel so a second read breaks the script.
  private struct Setup {
    let chip: ChipSerial
    let certificate: Data
    let card: SecureMessagingMirrorCard
    let operations: CardOperations

    init(travel: [ResponseApdu]) throws {
      chip = try #require(ChipSerial(value: "XA1234567"))
      let leaf = WireHex.data("3002ABCD")
      card = SecureMessagingChannelTests.registrationCard(
        [.selectedFile, .selectedFile, ResponseApdu(payload: leaf, statusWord: .success)] + travel)
      let secure = try SecureMessagingChannelTests.channel(over: card)
      operations = CardOperations(channel: secure, numbering: .citizen)
      certificate = try operations.sessionCertificate(.authentication)
      operations.referenceMemo.activatedNumbering = .citizen
      operations.referenceMemo.observedChip = chip
    }
  }

  /// Use the negotiated card keys for protected file reads.
  private final class TravelCard: CardChannel {
    let opening: SyntheticPaceCard<BrainpoolP384r1>
    let replies: [ResponseApdu]
    private let accessLength: Int
    private(set) var accessReads: [Data] = []
    private(set) var files: SecureMessagingMirrorCard?
    var readChunkLength: ReadChunkLength { .plain }

    init(_ configuration: SyntheticPaceCard<BrainpoolP384r1>.Configuration, replies: [ResponseApdu])
    {
      opening = SyntheticPaceCard(configuration)
      accessLength = configuration.cardAccess.count
      self.replies = replies
    }

    func transmit(_ payload: Data) throws -> Data {
      if let files { return try files.transmit(payload) }
      if payload.dropFirst().first == SyntheticPaceCardValues.readBinary {
        accessReads.append(payload)
        if accessReads.count == 1 {
          let count = try #require(UInt8(exactly: accessLength))
          return StatusWord.wrongExpectedLength(availableLength: count).fixtureBytes
        }
      }
      let response = try opening.transmit(payload)
      if opening.generalAuthenticateCount == SyntheticPaceCardValues.paceRounds,
        let keys = opening.sessionKeys
      {
        files = SecureMessagingMirrorCard(
          encryptionKey: keys.encryptionKey, macKey: keys.macKey,
          responses: replies.map { ($0.payload, $0.statusWord.fixtureBytes) }, fault: .honest)
      }
      return response
    }
  }

  private static func imageReplies() -> [ResponseApdu] {
    let raw = Data(TravelDocumentMrzTests.sampleTd1Mrz().utf8)
    let zone = DerEncoder.tlv(
      UInt8(IcaoTlv.Tag.dataGroup1.rawValue), WireHex.data("5F1F") + Data([UInt8(raw.count)]) + raw)
    let face = TravelDocumentImageTests.face(WireHex.data("FFD8FFDA0008010100003F0001FF0002FFD9"))
    let signature = WireHex.data("67180201015F4312FFD8FFDA0008010100003F0001FF0002FFD9")
    let files: [(ShortFileIdentifier, Data)] = [
      (.machineReadableZone, zone), (.encodedFace, face), (.displayedSignature, signature),
    ]
    let sod = TravelDocumentMrzTests.buildSod(
      hashes: files.map { ($0.0.value, Data(SHA256.hash(data: $0.1))) })
    let chunks =
      TravelDocumentInventoryTests.sfiReadScript(
        sfi: ShortFileIdentifier.securityObject.value, file: sod)
      + TravelDocumentInventoryTests.sfiReadScript(
        sfi: ShortFileIdentifier.machineReadableZone.value, file: zone)
    let headers = chunks.compactMap { ResponseApdu(raw: WireHex.data($0.1)) }
    let probe = TravelDocumentValues.headerProbeLength
    let bodies: [Data] = [
      face.prefix(probe), signature.prefix(probe),
      Data(face.dropFirst(probe)), Data(signature.dropFirst(probe)),
    ]
    return [.selectedFile] + headers
      + bodies.map { ResponseApdu(payload: $0, statusWord: .success) }
  }

  @Test
  internal func readerOpensMatchesAndReadsBothImagesInOneSession() throws {
    let configuration = try PaceEstablishmentTests.citizenConfiguration()
    let number = try #require(CardAccessNumber(digits: configuration.passwordDigits))
    let leaf = WireHex.data("3002ABCD")
    let identity: [ResponseApdu] = [
      .selectedFile, .selectedFile, ResponseApdu(payload: leaf, statusWord: .success),
    ]
    let replies = identity + Self.imageReplies()
    let card = TravelCard(configuration, replies: replies)
    let channel = try CardOperations.openTravelDocumentChannel(
      over: card, password: PacePassword(cardAccessNumber: number))
    let start = try #require(ReadOffset(value: .zero))
    let reads = try [ReadChunkLength.plain.count, configuration.cardAccess.count].map { count in
      let length = try #require(ExpectedResponseLength(count: count))
      return FineidTestVector.command(.readBinary(offset: start, expectedLength: length)).encoded
    }
    #expect(card.accessReads == reads)
    var events: [TravelDocumentProgress] = []
    let document = try CardOperations.readTravelDocument(
      over: channel, selection: .images, expectedCertificate: leaf
    ) { events.append($0) }
    let files = try #require(card.files)
    #expect(files.receivedHeaders.count == replies.count)
    #expect(files.recoveredCommandData.first == Data(ApplicationIdentifier.fineidApplication.bytes))
    #expect(
      files.recoveredCommandData[identity.count]
        == Data(ApplicationIdentifier.travelDocumentApplication.bytes))
    #expect(document.sodIntegrity?.matchedGroups == [.dg1, .dg2, .dg7])
    #expect(document.faceImage != nil)
    #expect(document.signatureImage != nil)
    #expect(events.last?.percentage == 100)
  }

  @Test
  internal func setupContinuesFromTheAuthenticationReadWithoutReopening() throws {
    let replies = Self.imageReplies()
    let setup = try Setup(travel: replies)
    let before = setup.card.receivedHeaders.count
    var events: [TravelDocumentProgress] = []
    let document = try setup.operations.readSetupTravelImages(
      chip: setup.chip, certificate: setup.certificate
    ) { events.append($0) }
    #expect(setup.card.receivedHeaders.count == before + replies.count)
    #expect(
      setup.card.recoveredCommandData[before]
        == Data(ApplicationIdentifier.travelDocumentApplication.bytes))
    #expect(document.sodIntegrity?.matchedGroups == [.dg1, .dg2, .dg7])
    #expect(document.faceImage != nil)
    #expect(document.signatureImage != nil)
    #expect(events.last?.percentage == 100)
  }

  @Test
  internal func wrongEnrollmentNeverSelectsTravelAndMissingApplicationLeavesSetupIntact() throws {
    let setup = try Setup(travel: [ResponseApdu(payload: Data(), statusWord: .fileNotFound)])
    let other = try #require(ChipSerial(value: "XA1234568"))
    let count = setup.card.receivedHeaders.count
    for (chip, certificate) in [(other, setup.certificate), (setup.chip, Data([1]))] {
      #expect(throws: CardOperationError.travelDocumentMismatch) {
        try setup.operations.readSetupTravelImages(chip: chip, certificate: certificate) { _ in
          Issue.record("Unexpected progress")
        }
      }
    }
    #expect(setup.card.receivedHeaders.count == count)
    #expect(throws: CardOperationError.travelDocumentNotPresent) {
      try setup.operations.readSetupTravelImages(chip: setup.chip, certificate: setup.certificate) {
        _ in Issue.record("Unexpected progress")
      }
    }
    #expect(try setup.operations.sessionCertificate(.authentication) == setup.certificate)
    #expect(setup.card.receivedHeaders.count == count + 1)
  }
}
