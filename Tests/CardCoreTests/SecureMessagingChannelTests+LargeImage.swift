// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

extension SecureMessagingChannelTests {
  private static let imageStart = TravelDocumentValues.headerProbeLength
  private static let bodyLength = ReadOffset.maximumAddressableLength - imageStart

  @Test(arguments: [StatusWord.success, .endOfFile])
  internal func aFullImageBodyUsesOneAuthenticatedCommand(_ status: StatusWord) throws {
    let image = Data(repeating: 1, count: Self.bodyLength)
    let card = SecureMessagingMirrorCard(
      encryptionKey: WireHex.data(Self.encryptionKeyHex),
      macKey: WireHex.data(Self.macKeyHex),
      responses: [(image, status.fixtureBytes)],
      fault: .honest,
      responseBudget: Int(UInt16.max))
    let channel = try Self.channel(over: card)
    #expect(
      try channel.readTravelImage(
        file: .encodedFace, offset: Self.imageStart, length: image.count) == nil)
    channel.enableExtendedTravelImages()
    #expect(
      try channel.readTravelImage(
        file: .securityObject, offset: Self.imageStart, length: image.count) == nil)
    let result = try channel.readTravelImage(
      file: .encodedFace, offset: Self.imageStart, length: image.count)
    #expect(result == image)
    #expect(card.receivedCommands.count == 1)
    let wire = try #require(card.receivedCommands.first)
    let start = UInt8(Self.imageStart)
    let size = UInt16(image.count)
    let length = withUnsafeBytes(of: size.bigEndian) { Data($0) }
    let prefix = WireHex.data("0CB082") + Data([start]) + WireHex.data("00000E9702") + length
    #expect(wire.starts(with: prefix))
    #expect(wire.suffix(MemoryLayout<UInt16>.size) == Data([0, 0]))
  }

  @Test(arguments: [StatusWord.wrongLength, .wrongExpectedLength(availableLength: 128)])
  internal func onlyAnAuthenticatedLengthRefusalPermitsShortReads(_ status: StatusWord) throws {
    let card = Self.registrationCard([ResponseApdu(payload: Data(), statusWord: status)])
    let channel = try Self.channel(over: card)
    channel.enableExtendedTravelImages()
    for file in [ShortFileIdentifier.displayedSignature, .encodedFace] {
      #expect(
        try channel.readTravelImage(
          file: file, offset: Self.imageStart, length: Self.bodyLength) == nil)
    }
    #expect(card.receivedCommands.count == 1)
    #expect(!channel.failed)
  }

  @Test(
    arguments: [
      StatusWord.success, .endOfFile, .wrongLength, .wrongExpectedLength(availableLength: 128),
    ])
  internal func anIncompleteImageCannotBeRetriedOnTheChannel(_ status: StatusWord) throws {
    let card = Self.registrationCard([ResponseApdu(payload: Data([1]), statusWord: status)])
    let channel = try Self.channel(over: card)
    channel.enableExtendedTravelImages()
    #expect(throws: SecureMessagingChannel.Failure.malformedResponse) {
      try channel.readTravelImage(
        file: .encodedFace, offset: Self.imageStart, length: Self.bodyLength)
    }
    #expect(channel.failed)
    #expect(card.receivedCommands.count == 1)
  }

  @Test(arguments: [true, false])
  internal func aKnownLeafNeedsOneCompleteMatchingReply(_ sameCard: Bool) throws {
    let leaf = DerEncoder.tlv(0x30, Data(repeating: 1, count: 512))
    let delivered = sameCard ? leaf : Data(repeating: 2, count: leaf.count)
    let selected = (Data(), StatusWord.success.fixtureBytes)
    let mirror = SecureMessagingMirrorCard(
      encryptionKey: WireHex.data(Self.encryptionKeyHex),
      macKey: WireHex.data(Self.macKeyHex),
      responses: [selected, selected, (delivered, StatusWord.success.fixtureBytes)],
      fault: .honest,
      responseBudget: Int(UInt16.max))
    let channel = try Self.channel(over: mirror)
    let card = CardOperations(channel: channel)
    if sameCard {
      try card.matchCitizenCertificate(leaf)
    } else {
      #expect(throws: CardOperationError.travelDocumentMismatch) {
        try card.matchCitizenCertificate(leaf)
      }
    }
    #expect(mirror.receivedCommands.count == 3)
    let wire = try #require(mirror.receivedCommands.last)
    #expect(wire.starts(with: WireHex.data("0CB0000000000E97020204")))
  }

  @Test(arguments: [StatusWord.wrongLength, .wrongExpectedLength(availableLength: 128)])
  internal func aLengthRefusalRestartsOnlyTheCertificateAtZero(_ status: StatusWord) throws {
    let leaf = DerEncoder.tlv(0x30, Data(repeating: 1, count: 300))
    let split = ReadChunkLength.secureMessagingCeiling
    let mirror = Self.registrationCard([
      .selectedFile, .selectedFile, ResponseApdu(payload: Data(), statusWord: status),
      ResponseApdu(payload: leaf.prefix(split), statusWord: .success),
      ResponseApdu(payload: Data(leaf.dropFirst(split)), statusWord: .success),
    ])
    let channel = try Self.channel(over: mirror)
    channel.enableExtendedTravelImages()
    try CardOperations(channel: channel).matchCitizenCertificate(leaf)
    #expect(mirror.receivedCommands.count == 5)
    let firstShort = try #require(mirror.receivedCommands.dropFirst(3).first)
    #expect(firstShort.starts(with: WireHex.data("0CB00000")))
    #expect(channel.extendedTravelImages)
  }

  @Test
  internal func aKnownLeafCanSelectByFileIdentifier() throws {
    let leaf = DerEncoder.tlv(0x30, Data(repeating: 1, count: 300))
    let selected = (Data(), StatusWord.success.fixtureBytes)
    let mirror = SecureMessagingMirrorCard(
      encryptionKey: WireHex.data(Self.encryptionKeyHex),
      macKey: WireHex.data(Self.macKeyHex),
      responses: [
        selected, (Data(), StatusWord.fileNotFound.fixtureBytes), selected,
        (leaf, StatusWord.success.fixtureBytes),
      ],
      fault: .honest,
      responseBudget: Int(UInt16.max))
    try CardOperations(channel: Self.channel(over: mirror)).matchCitizenCertificate(leaf)
    #expect(mirror.receivedCommands.count == 4)
    let retry = try #require(mirror.receivedCommands.dropFirst(2).first)
    #expect(retry.starts(with: WireHex.data("0CA4000C")))
  }

  @Test
  internal func aTruncatedCertificateCannotStartAnotherRead() throws {
    let mirror = Self.registrationCard([
      .selectedFile, .selectedFile, ResponseApdu(payload: Data([1]), statusWord: .success),
    ])
    let channel = try Self.channel(over: mirror)
    #expect(throws: SecureMessagingChannel.Failure.malformedResponse) {
      try CardOperations(channel: channel).matchCitizenCertificate(Data(repeating: 1, count: 512))
    }
    #expect(channel.failed)
    #expect(mirror.receivedCommands.count == 3)
  }
}
