// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct CommandApduTests {
  /// ISO/IEC 7816-4 short Le zero denotes the full response range.
  private static let maximumShortResponse = 256

  /// ISO/IEC 7816-4 READ BINARY offset addressing requires the top P1 bit clear.
  private static let lastBinaryOffset: UInt16 = 0x7FFF

  @Test("A SELECT path uses complete file identifiers within short Lc")
  internal func pathLength() throws {
    let fid = WireHex.data("ADF1")
    let capacity = Int(UInt8.max) / fid.count
    let path = Array(repeating: FileIdentifier.estonianAwpDirectory, count: capacity)
    let expected = WireHex.data("00A4080CFE") + Data(path.flatMap { _ in fid })
    let largest = try #require(CommandApdu.selectByPath(path))
    #expect(largest.encoded == expected)
    #expect(CommandApdu.selectByPath([]) == nil)
    #expect(CommandApdu.selectByPath(path + [.estonianDocumentNumberPlain]) == nil)
  }

  @Test
  internal func selectFineidApplicationMatchesTheWireVector() {
    // FINEID S1 v4.2: SELECT by AID, no FCI. Header 00 A4 04 0C,
    // Lc 0C, then the DVV-documented AID.
    let command = CommandApdu.selectApplication(.fineidApplication)
    #expect(
      command.encoded == WireHex.data("00A4040C0CA000000063504B43532D3135")
    )
  }

  @Test
  internal func retryCounterProbesForEveryRole() {
    // FINEID S1 v4.2 §3.5.1.1: VERIFY with Lc=00 probes the counter
    // without consuming an attempt. P2 selects the credential.
    #expect(
      CommandApdu.readRetryCounter(role: .pin1, references: .citizen).encoded
        == FineidTestVector.probe(.citizenPin1).encoded
    )
    #expect(
      CommandApdu.readRetryCounter(role: .pin2, references: .citizen).encoded
        == FineidTestVector.probe(.citizenPin2).encoded
    )
    #expect(
      CommandApdu.readRetryCounter(role: .puk, references: .citizen).encoded
        == FineidTestVector.probe(.citizenPuk).encoded
    )
  }

  @Test
  internal func retryCounterProbesTheOrganizationNumbering() {
    // FINEID S4-2 v4.0 §4.2: PIN AUTH 03, PIN SIG 04, PIN PUK 12.
    #expect(
      CommandApdu.readRetryCounter(role: .pin1, references: .organization).encoded
        == FineidTestVector.probe(.organizationPinAuth).encoded
    )
    #expect(
      CommandApdu.readRetryCounter(role: .pin2, references: .organization).encoded
        == FineidTestVector.probe(.organizationPinSig).encoded
    )
    #expect(
      CommandApdu.readRetryCounter(role: .puk, references: .organization).encoded
        == FineidTestVector.probe(.organizationPuk).encoded
    )
  }

  @Test
  internal func selectElementaryFileMatchesTheWireVector() {
    // FINEID S1 v4.2 §3.2.2: select EF under the current DF, no
    // response data. EF.TokenInfo is 5032, EF.ODF is 5031.
    #expect(
      CommandApdu.selectElementaryFile(.tokenInfo).encoded
        == WireHex.data("00A4020C025032")
    )
    #expect(
      CommandApdu.selectElementaryFile(.objectDirectory).encoded
        == WireHex.data("00A4020C025031")
    )
  }

  @Test
  internal func getResponseEncodesTheAnnouncedCount() {
    let available: UInt8 = 37
    #expect(
      CommandApdu.getResponse(announcedCount: available).encoded
        == WireHex.data("00C0000025")
    )
    // Zero announces 256 or more; Le 00 requests the maximum.
    #expect(
      CommandApdu.getResponse(announcedCount: 0).encoded
        == WireHex.data("00C0000000")
    )
  }

  @Test
  internal func readBinaryEncodesOffsetAndLength() throws {
    let start = try #require(ReadOffset(value: 0))
    let offsetWithDistinctOctets: UInt16 = 0x1234
    let blockByteCount = 16
    let deep = try #require(ReadOffset(value: offsetWithDistinctOctets))
    let block = try #require(ExpectedResponseLength(count: blockByteCount))
    let maximum = try #require(
      ExpectedResponseLength(count: Self.maximumShortResponse)
    )

    // Le 00 encodes "up to 256".
    #expect(
      CommandApdu.readBinary(offset: start, expectedLength: maximum).encoded
        == WireHex.data("00B0000000")
    )
    // Offset 4660 (hex 1234) splits across P1-P2.
    #expect(
      CommandApdu.readBinary(offset: deep, expectedLength: block).encoded
        == WireHex.data("00B0123410")
    )
  }

  @Test
  internal func readOffsetRefusesAboveFifteenBits() {
    #expect(ReadOffset(value: Self.lastBinaryOffset) != nil)
    #expect(ReadOffset(value: Self.lastBinaryOffset + 1) == nil)
  }

  @Test
  internal func expectedLengthRefusesZeroAndOversize() {
    #expect(ExpectedResponseLength(count: 0) == nil)
    #expect(ExpectedResponseLength(count: 1) != nil)
    #expect(
      ExpectedResponseLength(count: Self.maximumShortResponse + 1) == nil
    )
  }

  @Test
  internal func structuredSignatureAcceptsOnlyProtectedMaximumLengthPso() throws {
    // Synthetic secure-messaging body: the parser intentionally treats it
    // as opaque and only separates the short case-4 APDU framing.
    let protectedMaximum = WireHex.data(
      "0C2A9E9A0D9701008E08000102030405060700")
    let parsed = try #require(
      CommandApdu.structuredProtectedSignature(protectedMaximum))
    // ISO/IEC 7816-8 PSO:CDS with secure messaging.
    let protectedSignatureHeader = WireHex.data("0C2A9E9A")
    let header = [parsed.cla, parsed.ins, parsed.parameter1, parsed.parameter2]
    #expect(header.elementsEqual(protectedSignatureHeader))
    #expect(parsed.data == WireHex.data("9701008E080001020304050607"))
    #expect(parsed.expectedLength == 0)

    let exactLengthEcdsa = WireHex.data(
      "0C2A9E9A0D9701608E08000102030405060760")
    #expect(CommandApdu.structuredProtectedSignature(exactLengthEcdsa) == nil)
    #expect(
      CommandApdu.structuredProtectedSignature(
        WireHex.data("0CB000000D9701008E08000102030405060700")
      ) == nil
    )
  }

  @Test
  internal func verifyPin1MatchesTheWireVector() {
    // FINEID S1 v4.2 §3.5.2 example shape: 00 20 00 11 0C, then the
    // ASCII digits right-padded with zero bytes to twelve.
    guard let pin = Pin1(digits: FineidTestVector.Entry.sixDigits.rawValue) else {
      Issue.record("valid PIN failed to construct")
      return
    }
    let command = CredentialBearingCommand.verifyPin1(
      pin.consumeForSingleTransmission(),
      references: .citizen
    )
    #expect(
      command.intoTransportPayload()
        == FineidTestVector.verify(.citizenPin1, .sixDigits).encoded
    )
  }
}
