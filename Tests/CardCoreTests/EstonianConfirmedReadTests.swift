// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// EstEID 2025 confirmed-EOF reads (`readBinaryConfirmed`, `EF.5007` hidden
/// extra byte rejection) and `"QSCD Application"` AID fallback for `EF.3421`.
@Suite
internal struct EstonianConfirmedReadTests {
  /// Synthetic card imposing a fixed read cap smaller than `ReadChunkLength.plain`.
  private final class CappedReadCard: CardChannel {
    private static let parameter1Index = 2
    private static let parameter2Index = 3
    private static let expectedLengthIndex = 4
    private static let maximumShortLength = 256
    private static let statusSuccess = Data([0x90, 0x00])

    private let file: Data
    private let maxReadLength: Int

    var readChunkLength: ReadChunkLength { .plain }

    init(file: Data, maxReadLength: Int) {
      self.file = file
      self.maxReadLength = maxReadLength
    }

    func transmit(_ payload: Data) -> Data {
      let bytes = Array(payload)
      let offset =
        (Int(bytes[Self.parameter1Index]) << UInt8.bitWidth)
        | Int(bytes[Self.parameter2Index])
      let expectedByte = bytes[Self.expectedLengthIndex]
      let want = expectedByte == 0 ? Self.maximumShortLength : Int(expectedByte)
      let capped = min(want, maxReadLength)
      let start = min(offset, file.count)
      let end = min(offset + capped, file.count)
      return Data(file[start..<end]) + Self.statusSuccess
    }
  }

  @Test
  internal func readBinaryConfirmedMarksIncompleteWhenNextOffsetProbeReturnsData() throws {
    let card = CappedReadCard(file: Data(repeating: 0x58, count: 40), maxReadLength: 32)
    let operations = CardOperations(channel: card)

    let result = try operations.readBinaryConfirmed()
    #expect(result.end == .incomplete)
    #expect(result.bytes.count == 32)
  }

  @Test
  internal func documentNumberRejectsShortChunkFollowedByExtraByte() {
    let aidHex = "A000000063504B43532D3135"
    let prefixHex = Data("AB1234567".utf8).map { String(format: "%02X", $0) }.joined()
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
    let certHex = fakeCert.map { String(format: "%02X", $0) }.joined()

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
