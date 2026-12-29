// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Exact-length READ BINARY fallback for EstEID 2025 `EF.5007` when Secure
/// Messaging rejects both `Le=10` and `Le=0` with empty `6282`.
@Suite
internal struct EstonianDocumentNumberSmFallbackTests {
  private static let encryptionKeyHex = """
    000102030405060708090A0B0C0D0E0F\
    101112131415161718191A1B1C1D1E1F
    """
  private static let macKeyHex = """
    202122232425262728292A2B2C2D2E2F\
    303132333435363738393A3B3C3D3E3F
    """
  private static let successStatus = EstonianEidTestFixture.status(.success)
  private static let endOfFileStatus = EstonianEidTestFixture.status(.endOfFile)
  private static let wrongOffsetStatus = EstonianEidTestFixture.status(.wrongParametersP1P2)
  private static let securityErrorStatus = EstonianEidTestFixture.status(.securityNotSatisfied)

  private static func makeFallbackChannel(
    exactResponse: Data? = nil,
    trailingResponse: Data? = nil
  ) -> ScriptedChannel {
    let docBytes = Data(EstonianEidTestFixture.syntheticDocNumber2025.utf8)
    // GED24035 section 8.5 and ISO 7816-4 READ BINARY. The first
    // request probes one byte beyond PD7. Le=00 asks for the maximum.
    let select = WireHex.data("00A4040C0CA000000063504B43532D3135")
    var exchanges: [(Data, Data)] = [
      (select, Self.successStatus),
      (WireHex.data("00A4080C04DFDD5007"), Self.successStatus),
      (WireHex.data("00B000000A"), Self.endOfFileStatus),
      (WireHex.data("00B0000000"), Self.endOfFileStatus),
      (WireHex.data("00B0000009"), exactResponse ?? (docBytes + Self.successStatus)),
    ]
    if let trailingResponse {
      exchanges.append((WireHex.data("00B0000901"), trailingResponse))
    }
    exchanges.append((select, Self.successStatus))
    return ScriptedChannel(wire: exchanges)
  }

  private static func makeSecureMessagingChannel(
    trailingStatus: Data,
    fault: SecureMessagingMirrorCard.Fault
  ) throws -> (channel: SecureMessagingChannel, card: SecureMessagingMirrorCard) {
    let docBytes = Data(EstonianEidTestFixture.syntheticDocNumber2025.utf8)
    let card = SecureMessagingMirrorCard(
      encryptionKey: WireHex.data(Self.encryptionKeyHex),
      macKey: WireHex.data(Self.macKeyHex),
      responses: [
        (payload: Data(), statusWord: Self.successStatus),
        (payload: Data(), statusWord: Self.successStatus),
        (payload: Data(), statusWord: Self.endOfFileStatus),
        (payload: Data(), statusWord: Self.endOfFileStatus),
        (payload: docBytes, statusWord: Self.successStatus),
        (payload: Data(), statusWord: trailingStatus),
        (payload: Data(), statusWord: Self.successStatus),
      ],
      fault: fault
    )
    let keys = try #require(
      PaceSessionKeys(
        encryptionKey: WireHex.data(Self.encryptionKeyHex),
        macKey: WireHex.data(Self.macKeyHex)
      )
    )
    return (SecureMessagingChannel(wrapping: card, sessionKeys: keys), card)
  }

  @Test
  internal func estonian2025DocumentNumberAcceptsEmpty6282And6B00EofProbesOnly() throws {
    #expect(Self.wrongOffsetStatus == Data([0x6B, 0x00]))
    for eofStatus in [Self.endOfFileStatus, Self.wrongOffsetStatus] {
      let channel = Self.makeFallbackChannel(trailingResponse: eofStatus)
      let operations = CardOperations(channel: channel, numbering: .estonian2025)
      let number = try operations.readEstonian2025DocumentNumber()
      #expect(number.value == EstonianEidTestFixture.syntheticDocNumber2025)
      #expect(channel.isExhausted)
    }
    let emptySuccessChannel = Self.makeFallbackChannel(trailingResponse: Self.successStatus)
    let emptySuccessOps = CardOperations(channel: emptySuccessChannel, numbering: .estonian2025)
    #expect(throws: CardOperationError.tokenInfoMalformed) {
      _ = try emptySuccessOps.readEstonian2025DocumentNumber()
    }
    #expect(emptySuccessChannel.isExhausted)
  }

  @Test
  internal func estonian2025DocumentNumberRejectsTrailingBytesAndTruncatedExactRead() throws {
    let trailingSuccess = Data([UInt8(ascii: "0")]) + Self.successStatus
    let trailingEof = Data([UInt8(ascii: "0")]) + Self.endOfFileStatus
    for trailing in [trailingSuccess, trailingEof] {
      let channel = Self.makeFallbackChannel(trailingResponse: trailing)
      let operations = CardOperations(channel: channel, numbering: .estonian2025)
      #expect(throws: CardOperationError.tokenInfoMalformed) {
        _ = try operations.readEstonian2025DocumentNumber()
      }
      #expect(channel.isExhausted)
    }
    let truncatedExact = Data("AA00".utf8) + Self.successStatus
    let truncatedChannel = Self.makeFallbackChannel(exactResponse: truncatedExact)
    let truncatedOps = CardOperations(channel: truncatedChannel, numbering: .estonian2025)
    #expect(throws: CardOperationError.tokenInfoMalformed) {
      _ = try truncatedOps.readEstonian2025DocumentNumber()
    }
    #expect(truncatedChannel.isExhausted)
  }

  @Test
  internal func estonian2025DocumentNumberPropagatesSecurityErrorEvenWithDiagnosticPayload()
    throws
  {
    for response in [Self.securityErrorStatus, Data([1]) + Self.securityErrorStatus] {
      let channel = Self.makeFallbackChannel(trailingResponse: response)
      let operations = CardOperations(channel: channel, numbering: .estonian2025)
      #expect(throws: CardOperationError.readFailed(.unexpectedStatus(.securityNotSatisfied))) {
        _ = try operations.readEstonian2025DocumentNumber()
      }
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func estonian2025DocumentNumberFallbackWorksOverAuthenticatedSecureMessaging() throws {
    let beforeEofProbe: [UInt8?] = [
      nil,
      nil,
      UInt8(DocumentNumber.probeReadCap),
      // The first protected fragment ends at EOF, so there is no second fragment.
      UInt8(ReadChunkLength.secureMessagingCeiling),
      UInt8(DocumentNumber.characterCount),
    ]
    let probeIndex = beforeEofProbe.endIndex
    let expectedLengths = beforeEofProbe + [1, nil]
    for trailingStatus in [Self.endOfFileStatus, Self.wrongOffsetStatus] {
      let (channel, card) = try Self.makeSecureMessagingChannel(
        trailingStatus: trailingStatus,
        fault: .honest
      )
      let operations = CardOperations(channel: channel, numbering: .estonian2025)
      let number = try operations.readEstonian2025DocumentNumber()
      #expect(number.value == EstonianEidTestFixture.syntheticDocNumber2025)
      #expect(card.receivedExpectedLengths == expectedLengths)
    }

    // A corrupted EOF response must halt the secure channel before
    // the application can be reselected.
    let (tamperedChannel, tamperedCard) = try Self.makeSecureMessagingChannel(
      trailingStatus: Self.endOfFileStatus,
      fault: .tamperedMacAt(responseIndex: probeIndex)
    )
    let tamperedOps = CardOperations(channel: tamperedChannel, numbering: .estonian2025)
    #expect(throws: SecureMessagingChannel.Failure.macMismatch) {
      _ = try tamperedOps.readEstonian2025DocumentNumber()
    }
    #expect(tamperedCard.receivedExpectedLengths.count == probeIndex + 1)
  }
}
