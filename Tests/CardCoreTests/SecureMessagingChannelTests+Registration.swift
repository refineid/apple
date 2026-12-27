// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

extension SecureMessagingChannelTests {
  private final class ObservedCard: CardReadObserver {
    private let card: SecureMessagingMirrorCard
    fileprivate private(set) var reads: [CommandApdu] = []
    fileprivate var readChunkLength: ReadChunkLength { card.readChunkLength }

    fileprivate init(_ card: SecureMessagingMirrorCard) { self.card = card }
    fileprivate func transmit(_ payload: Data) throws -> Data { try card.transmit(payload) }
    fileprivate func completedRead(_ command: CommandApdu, count _: Int, status _: StatusWord) {
      reads.append(command)
    }
  }

  /// Check the selected file, operation, offset and length.
  ///
  /// A status query must have an empty credential field.
  private static func expectSerialRead(
    on card: SecureMessagingMirrorCard,
    continuingFor remaining: ExpectedResponseLength? = nil,
    followedBy probe: CommandApdu? = nil
  ) throws {
    let start = try #require(ReadOffset(value: .zero))
    let window = try #require(ExpectedResponseLength(count: TokenInfoFixture.observedReadLength))
    var commands: [CommandApdu] = [
      .selectElementaryFile(.tokenInfo), .readBinary(offset: start, expectedLength: window),
    ]
    if let remaining {
      let next = try #require(ReadOffset(value: UInt16(window.count)))
      commands.append(.readBinary(offset: next, expectedLength: remaining))
    }
    if let probe { commands.append(probe) }
    let parts = try commands.map { try SecureMessagingChannel.commandParts(of: $0.encoded) }
    #expect(card.receivedHeaders == parts.map(\.header))
    #expect(card.recoveredCommandData == parts.map(\.data))
    #expect(card.receivedExpectedLengths == parts.map(\.expectedLength))
  }

  @Test
  internal func timedComparisonRequiresTheDiagnosticTransport() throws {
    let fixture = try TokenInfoFixture()
    let field = try #require(TokenInfoFile.SerialField(unvalidatedTokenInfo: fixture.minimal))
    let window = fixture.full.prefix(TokenInfoFixture.observedReadLength)
    let card = Self.registrationCard([
      .selectedFile, ResponseApdu(payload: window, statusWord: .success),
    ])
    let ordinary = try Self.channel(over: card)
    ordinary.pkcs15Selected = true
    #expect(throws: CardOperationError.self) {
      try CardOperations(channel: ordinary).measureTokenInfoSerial(against: field.chip)
    }
    #expect(card.receivedHeaders.isEmpty)

    let observer = ObservedCard(card)
    let observed = try Self.channel(over: observer)
    observed.pkcs15Selected = true
    let operations = CardOperations(channel: observed)
    #expect(try operations.measureTokenInfoSerial(against: field.chip))
    try Self.expectSerialRead(on: card)
    #expect(!observer.reads.isEmpty)
    #expect(!observed.freshCanSelection)
  }

  @Test
  internal func recognitionDoesNotQueryCredentialsOrTheCertificate() throws {
    let fixture = try TokenInfoFixture()
    let serial = fixture.minimal
    let window = fixture.full.prefix(TokenInfoFixture.observedReadLength)
    let card = Self.registrationCard([
      .selectedFile, ResponseApdu(payload: window, statusWord: .success),
    ])
    let secure = try Self.channel(over: card)
    secure.pkcs15Selected = true
    secure.freshCanSelection = true
    let operations = CardOperations(channel: secure)
    let expected = try #require(TokenInfoFile.SerialField(unvalidatedTokenInfo: serial))
    try operations.matchRegisteredSerial(expected)
    try Self.expectSerialRead(on: card)
    #expect(operations.resolvedNumbering == nil)
    #expect(operations.probedRetryCounter(role: .pin1) == nil)
    #expect(!secure.freshCanSelection)
    #expect(throws: CardOperationError.self) { try operations.matchRegisteredSerial(expected) }
  }

  @Test
  internal func registrationReadsTheCompleteFieldFromTheFirstWindow() throws {
    let fixture = try TokenInfoFixture()
    let window = fixture.full.prefix(TokenInfoFixture.observedReadLength)
    let card = Self.registrationCard([
      .selectedFile, ResponseApdu(payload: window, statusWord: .success),
    ])
    let secure = try Self.channel(over: card)
    secure.pkcs15Selected = true
    let operations = CardOperations(channel: secure, numbering: .citizen)
    _ = try operations.readTokenInfoChipSerial(for: .citizenSetup)
    #expect(
      operations.referenceMemo.observedSerial
        == TokenInfoFile.SerialField(unvalidatedTokenInfo: window))
    try Self.expectSerialRead(on: card)
    #expect(
      TokenInfoFile.SerialField(reply: ResponseApdu(payload: window, statusWord: .endOfFile)) == nil
    )
  }

  @Test
  internal func registrationContinuesLongFieldsWithoutGrantingTheLoginShortcut() throws {
    // The value alone fills a window, so its header forces continuation.
    let longSerial = DerEncoder.octetString(
      Data(repeating: UInt8(ascii: "a"), count: TokenInfoFixture.observedReadLength))
    for version in [TokenInfoFixture.version, TokenInfoFixture.negativeVersion] {
      let file = DerEncoder.sequence([version, longSerial])
      let card = Self.registrationCard([
        .selectedFile,
        ResponseApdu(
          payload: file.prefix(TokenInfoFixture.observedReadLength), statusWord: .success),
        ResponseApdu(
          payload: Data(file.dropFirst(TokenInfoFixture.observedReadLength)), statusWord: .success),
      ])
      let secure = try Self.channel(over: card)
      secure.pkcs15Selected = true
      let operations = CardOperations(channel: secure, numbering: .citizen)
      let serial = try? operations.readTokenInfoChipSerial(for: .citizenSetup)
      #expect((serial != nil) == (version == TokenInfoFixture.version))
      #expect(operations.referenceMemo.observedSerial == nil)
      let remaining = try #require(
        ExpectedResponseLength(count: file.count - TokenInfoFixture.observedReadLength))
      try Self.expectSerialRead(on: card, continuingFor: remaining)
    }
  }

  @Test
  internal func loginConfirmsTheCompleteSerialOnTheFreshChannelOnly() throws {
    let fixture = try TokenInfoFixture()
    let serial = fixture.minimal
    let current = VirtualIDCard.Scenario.registeredNearField.snapshot.card
    let card = try Self.registrationCard([
      .selectedFile, ResponseApdu(payload: serial, statusWord: .endOfFile),
      .pinStatus(current.pin1),
    ])
    let secure = try Self.channel(over: card)
    let operations = CardOperations(channel: secure)
    let expected = try #require(TokenInfoFile.SerialField(unvalidatedTokenInfo: serial))
    #expect(throws: CardOperationError.self) { try operations.confirmRegisteredSerial(expected) }
    #expect(card.receivedHeaders.isEmpty)
    secure.pkcs15Selected = true
    secure.freshCanSelection = true
    try operations.confirmRegisteredSerial(expected)
    #expect(!secure.freshCanSelection)
    #expect(operations.resolvedNumbering == .citizen)
    #expect(throws: CardOperationError.self) { try operations.confirmRegisteredSerial(expected) }
    let probe = CommandApdu.readRetryCounter(role: .pin1, references: .citizen)
    try Self.expectSerialRead(on: card, followedBy: probe)
  }

  @Test
  internal func substitutionsAndIncompleteRepliesNeverStartAnotherRead() throws {
    let fixture = try TokenInfoFixture()
    let binary = DerEncoder.octetString(Data([UInt8.max]))
    let serial = DerEncoder.sequence([TokenInfoFixture.version, binary])
    let rendered = try #require(TokenInfoFile(content: serial)?.serial)
    let ascii = DerEncoder.sequence([
      TokenInfoFixture.version, DerEncoder.octetString(Data(rendered.value.utf8)),
    ])
    let expected = try #require(TokenInfoFile.SerialField(unvalidatedTokenInfo: serial))
    #expect(TokenInfoFile(content: ascii)?.serial == expected.chip)
    let truncated = Data(serial.dropLast())
    let different = fixture.minimal
    for reply in [ascii, truncated, different, Data()] {
      let card = Self.registrationCard([
        .selectedFile, ResponseApdu(payload: reply, statusWord: .endOfFile),
      ])
      let secure = try Self.channel(over: card)
      secure.pkcs15Selected = true
      secure.freshCanSelection = true
      let operations = CardOperations(channel: secure)
      #expect(throws: CardOperationError.self) { try operations.confirmRegisteredSerial(expected) }
      try Self.expectSerialRead(on: card)
    }
  }
}
