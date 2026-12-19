// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// PACE secure-messaging framing: SFI 8-bit P2 vs 15-bit direct READ BINARY
/// splitting, odd-INS DO'85' (`GET DATA CBh`), and Case 1 empty `VERIFY`
/// MAC input without trailing padding block.
@Suite
internal struct SecureMessagingFramingTests {
  /// Captures raw wrapped commands and answers with valid DO'99'+DO'8E' envelopes.
  private final class RecordingPlainChannel: CardChannel {
    private static let blockByteCount = 16
    private static let statusTag: UInt8 = 0x99
    private static let macTag: UInt8 = 0x8E
    private static let outerSuccess = Data([0x90, 0x00])
    private static let initialReplies: [Data] = [Data([0x90, 0x00]), Data([0x63, 0xC5])]

    private let macKey: Data
    private var sendSequenceCounter = Data(repeating: 0, count: blockByteCount)
    private var replies = initialReplies

    var readChunkLength: ReadChunkLength { .plain }
    private(set) var sentCommands: [Data] = []

    init(macKey: Data) {
      self.macKey = macKey
    }

    func transmit(_ payload: Data) throws -> Data {
      sentCommands.append(payload)
      incrementCounter()
      incrementCounter()
      let status = replies.removeFirst()
      let statusObject = try #require(DerTlvRecord.encoded(tag: Self.statusTag, value: status))
      let mac = try AesCmac.secureMessagingTag(
        key: macKey,
        message: SecureMessagingChannel.padded(sendSequenceCounter + statusObject)
      )
      let macObject = try #require(DerTlvRecord.encoded(tag: Self.macTag, value: mac))
      return statusObject + macObject + Self.outerSuccess
    }

    private func incrementCounter() {
      var index = sendSequenceCounter.count - 1
      while index >= 0, sendSequenceCounter[index] == UInt8.max {
        sendSequenceCounter[index] = 0
        index -= 1
      }
      if index >= 0 { sendSequenceCounter[index] += 1 }
    }
  }

  @Test
  internal func splitProtectedReadDistinguishesDirect15BitFromSfi8BitOffsets() throws {
    let direct = try #require(
      try SecureMessagingChannel.splitProtectedRead(Data([0x00, 0xB0, 0x01, 0x00, 0x00]))
    )
    #expect(direct.first == Data([0x00, 0xB0, 0x01, 0x00, 0xDF]))
    #expect(direct.second == Data([0x00, 0xB0, 0x01, 0xDF, 0x21]))

    let sfiValid = try #require(
      try SecureMessagingChannel.splitProtectedRead(Data([0x00, 0xB0, 0x81, 0x00, 0x00]))
    )
    #expect(sfiValid.first == Data([0x00, 0xB0, 0x81, 0x00, 0xDF]))
    #expect(sfiValid.second == Data([0x00, 0xB0, 0x81, 0xDF, 0x21]))

    #expect(throws: SecureMessagingChannel.Failure.malformedCommand) {
      _ = try SecureMessagingChannel.splitProtectedRead(Data([0x00, 0xB0, 0x81, 0x21, 0x00]))
    }

    #expect(throws: SecureMessagingChannel.Failure.malformedCommand) {
      _ = try SecureMessagingChannel.splitProtectedRead(Data([0x00, 0xB0, 0x7F, 0x80, 0x00]))
    }
  }

  @Test
  internal func oddInsGetDataUsesDo85AndCase1VerifyHasNoTrailingPadBlock() throws {
    let kenc = Data(repeating: 0x11, count: 32)
    let kmac = Data(repeating: 0x22, count: 32)
    let keys = try #require(PaceSessionKeys(encryptionKey: kenc, macKey: kmac))

    let spy = RecordingPlainChannel(macKey: kmac)
    let channel = SecureMessagingChannel(wrapping: spy, sessionKeys: keys)

    let getData = Data([0x00, 0xCB, 0x00, 0xFF, 0x05, 0xA0, 0x03, 0x83, 0x01, 0x83, 0x00])
    let getDataReply = try channel.transmit(getData)
    #expect(getDataReply == Data([0x90, 0x00]))
    let firstBody = try #require(spy.sentCommands.first).dropFirst(5).dropLast(1)
    let firstRecords = try DerTlvRecord.sequence(in: Data(firstBody))
    #expect(firstRecords.contains { $0.tag == 0x85 })
    #expect(!firstRecords.contains { $0.tag == 0x87 })

    let case1Verify = Data([0x00, 0x20, 0x00, 0x03])
    let verifyReply = try channel.transmit(case1Verify)
    #expect(verifyReply == Data([0x63, 0xC5]))

    let secondWire = spy.sentCommands[1]
    let secondBody = Data(secondWire.dropFirst(5).dropLast(1))
    let secondRecords = try DerTlvRecord.sequence(in: secondBody)
    #expect(secondRecords.count == 1)
    #expect(secondRecords[0].tag == 0x8E)

    var expectedSsc = Data(repeating: 0x00, count: 16)
    expectedSsc[15] = 0x03
    let paddedHeader = SecureMessagingChannel.padded(Data([0x0C, 0x20, 0x00, 0x03]))
    let expectedMac = try AesCmac.secureMessagingTag(
      key: kmac,
      message: expectedSsc + paddedHeader
    )
    #expect(secondRecords[0].value == expectedMac)
  }
}
