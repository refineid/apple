// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// EstEID 2025 confirmed-EOF reads (`readBinaryConfirmed`, `EF.5007` hidden
/// extra byte rejection) and `"QSCD Application"` AID fallback for `EF.3421`.
@Suite
internal struct EstonianConfirmedReadTests {
  @Test("The first byte beyond a short chunk proves the read is incomplete")
  internal func readBinaryConfirmedMarksIncompleteWhenNextOffsetProbeReturnsData() throws {
    // ISO 7816-4 READ BINARY. Return seven bytes to the first read,
    // then one byte at offset seven.
    let channel = ScriptedChannel([
      ("00B0000080", "414243444546479000"),
      ("00B0000701", "489000"),
    ])
    let result = try CardOperations(channel: channel).readBinaryConfirmed()
    #expect(result.end == .incomplete)
    #expect(result.bytes == Data("ABCDEFG".utf8))
    #expect(channel.isExhausted)
  }

  @Test
  internal func documentNumberRejectsShortChunkFollowedByExtraByte() {
    let aidHex = "A000000063504B43532D3135"
    let prefixHex = Data("AB1234567".utf8).hexadecimal
    let channel = ScriptedChannel([
      ("00A4040C0C" + aidHex, "9000"),
      ("00A4080C04DFDD5007", "9000"),
      ("00B000000A", prefixHex + "9000"),
      ("00B0000901", "309000"),
      ("00A4040C0C" + aidHex, "9000"),
    ])
    let operations = CardOperations(channel: channel)

    #expect(throws: CardOperationError.tokenInfoMalformed) {
      _ = try operations.readEstonian2025DocumentNumber()
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func qualifiedCertificateFallsBackToQscdApplicationAid() throws {
    let pkcs15Aid = "A000000063504B43532D3135"
    let qscdAid = "51534344204170706C69636174696F6E"
    let fakeCert = DerEncoder.sequence([DerEncoder.integer(1)])
    let certHex = fakeCert.hexadecimal

    let channel = ScriptedChannel([
      ("00A4040C0C" + pkcs15Aid, "9000"),
      ("00A4020C025031", "6A82"),
      ("00A4080C04ADF23421", "6A86"),
      ("00A4010C02ADF2", "6A86"),
      ("00A4040C10" + qscdAid, "9000"),
      ("00A4020C023421", "9000"),
      ("00B0000080", certHex + "9000"),
      ("00A4040C0C" + pkcs15Aid, "9000"),
    ])
    let operations = CardOperations(channel: channel, numbering: .estonian2025)

    let certificate = try operations.readCertificate(.qualifiedSignature)
    #expect(certificate == fakeCert)
    #expect(channel.isExhausted)
  }
}
