// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// ID1 Developer Guide 2025 sections 6.1 and 9.1.1.
extension Estonian2018CardTests {
  @Test("An application or file refusal cannot be hidden by another SELECT")
  internal func preserveRefusals() {
    for refusal in [StatusWord.securityNotSatisfied, .conditionsNotSatisfied, .staleSecureChannel] {
      let response = EstonianEidTestFixture.status(refusal)
      let reason = CardOperationError.selectRejected(refusal)
      let application = ScriptedChannel(wire: [
        (WireHex.data("00A4040C10A000000077010800070000FE00000100"), response)
      ])
      let session = CardOperations(channel: application)
      #expect(throws: reason) { try session.selectEstonian2018Application() }
      #expect(application.isExhausted)
      let success = EstonianEidTestFixture.status(.success)
      for wire in [
        [(EstonianEidTestFixture.selectRoot2018, response)],
        [
          (EstonianEidTestFixture.selectRoot2018, success),
          (EstonianEidTestFixture.selectEf(.estonianDocumentNumberTlv), response),
        ],
      ] {
        let channel = ScriptedChannel(wire: wire)
        let operations = CardOperations(channel: channel, numbering: .estonian2018)
        #expect(throws: reason) { _ = try operations.readEstonian2018DocumentNumber() }
        #expect(channel.isExhausted)
      }
    }
  }

  @Test("Unsupported SELECT encodings can be retried by file identifier")
  internal func alternateSelection() throws {
    let channel = ScriptedChannel([
      ("00A4000C", "6A87"),
      ("00A4000C023F00", "9000"),
      ("00A4020C02D003", "6A86"),
      ("00A4000C02D003", "9000"),
      ("00B0000080", "04094141303030303030316282"),
    ])
    let operations = CardOperations(channel: channel, numbering: .estonian2018)
    let number = try operations.readEstonian2018DocumentNumber()
    #expect(number.value == "AA0000001")
    #expect(channel.isExhausted)
  }

  @Test("File identifier selection works for the personal-data fallback too")
  internal func missingDocumentAndAlternatePersonalData() throws {
    let channel = ScriptedChannel([
      ("00A4000C", "9000"),
      ("00A4020C02D003", "6A86"),
      ("00A4000C02D003", "6A82"),
      ("00A4000C", "9000"),
      ("00A4010C025000", "9000"),
      ("00A4020C025007", "6A86"),
      ("00A4000C025007", "9000"),
      ("00B000000A", "4141303030303030316282"),
    ])
    let operations = CardOperations(channel: channel, numbering: .estonian2018)
    let number = try operations.readEstonian2018DocumentNumber()
    #expect(number.value == "AA0000001")
    #expect(channel.isExhausted)
  }

  @Test("An empty success at the next offset does not confirm the end of EF.D003")
  internal func documentEofRequiresAStatus() {
    for probe in [
      [("00B0000B01", "9000")],
      [("00B0000B01", "6282"), ("00B0000B00", "9000")],
    ] {
      let channel = ScriptedChannel(
        [
          ("00A4000C", "9000"),
          ("00A4020C02D003", "9000"),
          ("00B0000080", "04094141303030303030319000"),
        ] + probe)
      let operations = CardOperations(channel: channel, numbering: .estonian2018)
      #expect(throws: CardOperationError.tokenInfoMalformed) {
        _ = try operations.readEstonian2018DocumentNumber()
      }
      #expect(channel.isExhausted)
    }
  }

  @Test("A refused certificate selection cannot silently choose the re-keyed certificate")
  internal func certificateSelectionRefused() {
    let channel = ScriptedChannel([
      ("00A4000C", "9000"),
      ("00A4010C02ADF1", "9000"),
      ("00A4020C023401", "6982"),
    ])
    let operations = CardOperations(channel: channel, numbering: .estonian2018)
    #expect(throws: CardOperationError.selectRejected(.securityNotSatisfied)) {
      _ = try operations.readEstonian2018Certificate(.authentication)
    }
    #expect(channel.isExhausted)
  }

  @Test("The alternate SELECT can also refuse access")
  internal func alternateRefusal() {
    let channel = ScriptedChannel([
      ("00A4000C", "9000"),
      ("00A4020C02D003", "6A82"),
      ("00A4000C02D003", "6982"),
    ])
    let operations = CardOperations(channel: channel, numbering: .estonian2018)
    #expect(throws: CardOperationError.selectRejected(.securityNotSatisfied)) {
      _ = try operations.readEstonian2018DocumentNumber()
    }
    #expect(channel.isExhausted)
  }

  @Test("A present EF.D003 cannot be replaced by a different file on malformed data")
  internal func malformedDocumentFile() throws {
    let doc = Data(EstonianEidTestFixture.syntheticDocNumber2018.utf8)
    let success = EstonianEidTestFixture.status(.success)
    let eof = EstonianEidTestFixture.status(.endOfFile)
    let valid = WireHex.data("0409") + doc
    let read = try EstonianEidTestFixture.readBinary(
      offset: .zero, count: ReadChunkLength.plain.count)
    let next = try EstonianEidTestFixture.readBinary(offset: UInt16(valid.count), count: 1)
    let start = [
      (EstonianEidTestFixture.selectRoot2018, success),
      (EstonianEidTestFixture.selectEf(.estonianDocumentNumberTlv), success),
    ]
    for suffix in [
      [(read, WireHex.data("0509") + doc + eof)],
      [(read, WireHex.data("048109") + doc + eof)],
      [(read, valid + Data([0]) + eof)],
      [(read, valid + success), (next, Data([0]) + success)],
    ] {
      let channel = ScriptedChannel(wire: start + suffix)
      let operations = CardOperations(channel: channel, numbering: .estonian2018)
      #expect(throws: CardOperationError.tokenInfoMalformed) {
        _ = try operations.readEstonian2018DocumentNumber()
      }
      #expect(channel.isExhausted)
    }
  }

  @Test("READ BINARY cannot supply a document number with a rejected offset")
  internal func rejectedRead() throws {
    let success = EstonianEidTestFixture.status(.success)
    let doc = Data(EstonianEidTestFixture.syntheticDocNumber2018.utf8)
    let read = try EstonianEidTestFixture.readBinary(
      offset: .zero, count: ReadChunkLength.plain.count)
    for status in [
      StatusWord.securityNotSatisfied, .conditionsNotSatisfied, .wrongParametersP1P2, .fileNotFound,
    ] {
      let response = WireHex.data("0409") + doc + EstonianEidTestFixture.status(status)
      let channel = ScriptedChannel(wire: [
        (EstonianEidTestFixture.selectRoot2018, success),
        (EstonianEidTestFixture.selectEf(.estonianDocumentNumberTlv), success),
        (read, response),
      ])
      let operations = CardOperations(channel: channel, numbering: .estonian2018)
      #expect(throws: CardOperationError.readFailed(.unexpectedStatus(status))) {
        _ = try operations.readEstonian2018DocumentNumber()
      }
      #expect(channel.isExhausted)
    }
  }
}
