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
    #expect(TokenInfoFile.serial(fromContent: fixture.minimal) == fixture.chip)
  }

  @Test
  internal func parsesLongFormOuterLength() throws {
    let fixture = try TokenInfoFixture()
    #expect(TokenInfoFile.serial(fromContent: fixture.full) == fixture.chip)
  }

  @Test
  internal func prefixRequiresTheWholeSerialInsideTheDeclaredSequence() throws {
    let fixture = try TokenInfoFixture()
    let full = fixture.full
    let serial = fixture.chip
    let complete = full.dropLast(TokenInfoFixture.label.count)
    #expect(TokenInfoFile.prefixContainsSerial(complete, expected: serial))
    for end in complete.indices {
      #expect(!TokenInfoFile.prefixContainsSerial(complete.prefix(end), expected: serial))
    }
    let missing = DerEncoder.sequence([TokenInfoFixture.version])
    let outside = missing + fixture.serialField
    #expect(!TokenInfoFile.prefixContainsSerial(outside, expected: serial))
    let different = DerEncoder.sequence([
      TokenInfoFixture.version, DerEncoder.octetString(Data("OTHER".utf8)),
    ])
    #expect(!TokenInfoFile.prefixContainsSerial(different, expected: serial))
  }

  @Test
  internal func registrationCannotTurnPrematureEofIntoACompleteSerial() throws {
    let fixture = try TokenInfoFixture()
    let prefix = fixture.full.prefix(TokenInfoFile.serialWindow)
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
      #expect(TokenInfoFile.serialField(in: file.prefix(TokenInfoFile.serialWindow)) == nil)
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
      #expect(TokenInfoFile.serial(fromContent: invalid) == nil)
    }
  }
}
