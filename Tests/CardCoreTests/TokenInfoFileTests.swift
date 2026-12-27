// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct TokenInfoFileTests {
  @Test
  internal func parsesMinimalTokenInfo() throws {
    let fixture = try TokenInfoFixture()
    #expect(TokenInfoFile(content: fixture.minimal)?.serial == fixture.chip)
  }

  @Test
  internal func parsesLongFormOuterLength() throws {
    let fixture = try TokenInfoFixture()
    #expect(TokenInfoFile(content: fixture.full)?.serial == fixture.chip)
  }

  @Test
  internal func prefixRequiresTheWholeSerialInsideTheDeclaredSequence() throws {
    let fixture = try TokenInfoFixture()
    let full = fixture.full
    let serial = fixture.chip
    func matches(_ payload: Data) -> Bool {
      let reply = ResponseApdu(payload: payload, statusWord: .success)
      return TokenInfoFile.SerialField(reply: reply)?.chip == serial
    }
    let complete = full.dropLast(TokenInfoFixture.label.count)
    #expect(matches(complete))
    for end in complete.indices {
      #expect(!matches(complete.prefix(end)))
    }
    let missing = DerEncoder.sequence([TokenInfoFixture.version])
    let outside = missing + fixture.serialField
    #expect(!matches(outside))
    let different = DerEncoder.sequence([
      TokenInfoFixture.version, DerEncoder.octetString(Data("OTHER".utf8)),
    ])
    #expect(!matches(different))
  }

  @Test
  internal func registrationCannotTurnPrematureEofIntoACompleteSerial() throws {
    let fixture = try TokenInfoFixture()
    let prefix = fixture.full.prefix(TokenInfoFixture.observedReadLength)
    for transport in [ReadChunkLength.plain, .secureMessaged] {
      for payload in [Data(), prefix] {
        var read = BinaryReadAssembler(mode: .registrationSerial, chunkLength: transport)
        read.accept(ResponseApdu(payload: payload, statusWord: .endOfFile))
        #expect(read.nextStep == .failed(.truncatedObject))
      }
    }
  }

  @Test
  internal func refusesInvalidSerialWindows() throws {
    let fixture = try TokenInfoFixture()
    let version = TokenInfoFixture.version
    let serial = fixture.serialField
    let oversized = DerEncoder.octetString(
      Data(repeating: .zero, count: BinaryReadAssembler.maximumTotalLength))
    let indefinite = Data([DerValues.tagSequence, DerValues.longFormMask])
    for file in [
      DerEncoder.sequence([version, DerEncoder.octetString(Data())]),
      DerEncoder.sequence([TokenInfoFixture.negativeVersion, serial]),
      DerEncoder.sequence([version, TokenInfoFixture.label]),
      TokenInfoFixture.expandedLength(of: fixture.minimal),
      DerEncoder.sequence([TokenInfoFixture.expandedLength(of: version), serial]),
      DerEncoder.sequence([version, TokenInfoFixture.expandedLength(of: serial)]),
      DerEncoder.sequence([version, serial, oversized]),
      indefinite + version + serial,
    ] {
      #expect(
        TokenInfoFile.SerialField(
          unvalidatedTokenInfo: file.prefix(TokenInfoFixture.observedReadLength)) == nil)
    }
  }

  @Test
  internal func refusedAndOversizedRepliesCannotSupplyASerial() throws {
    let fixture = try TokenInfoFixture()
    let refused = ResponseApdu(payload: fixture.minimal, statusWord: .securityNotSatisfied)
    let oversized = ResponseApdu(payload: fixture.full, statusWord: .success)
    #expect(TokenInfoFile.SerialField(reply: refused) == nil)
    #expect(TokenInfoFile.SerialField(reply: oversized) == nil)
  }

  @Test
  internal func packedSerialRoundTripsWithoutBecomingPrintedText() throws {
    let binary = Data([UInt8.max])
    let stored = try JSONEncoder().encode(["value": binary])
    let field = try JSONDecoder().decode(TokenInfoFile.SerialField.self, from: stored)
    let encoded = try JSONEncoder().encode(field)
    let bytes = try JSONDecoder().decode([String: Data].self, from: encoded)
    #expect(bytes["value"] == binary)
    let ascii = try JSONEncoder().encode(["value": Data(field.chip.value.utf8)])
    let other = try JSONDecoder().decode(TokenInfoFile.SerialField.self, from: ascii)
    #expect(other.chip == field.chip)
    #expect(field != other)
  }

  @Test
  internal func decodingValidatesTheStoredOctets() throws {
    let fixture = try TokenInfoFixture()
    let field = try #require(TokenInfoFile.SerialField(unvalidatedTokenInfo: fixture.minimal))
    let decoder = JSONDecoder()
    let saved = try JSONEncoder().encode(field)
    #expect(try decoder.decode(TokenInfoFile.SerialField.self, from: saved) == field)
    let tooLong = Data(repeating: UInt8(ascii: "x"), count: TokenInfoFixture.observedReadLength + 1)
    for invalid in [Data(), tooLong, Data(" ".utf8)] {
      let record = try JSONEncoder().encode(["value": invalid])
      #expect(throws: DecodingError.self) {
        try decoder.decode(TokenInfoFile.SerialField.self, from: record)
      }
    }
  }

  @Test
  internal func refusesMalformedStructures() throws {
    let fixture = try TokenInfoFixture()
    let version = TokenInfoFixture.version
    let serial = fixture.serialField
    for invalid in [
      serial, fixture.minimal.dropLast(), DerEncoder.sequence([serial, version]),
      DerEncoder.sequence([version, DerEncoder.octetString(Data())]), Data(),
    ] {
      #expect(TokenInfoFile(content: invalid)?.serial == nil)
    }
  }
}
