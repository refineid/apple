// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// Selection, completion and discovery boundaries independent of the card implementation.
@Suite
internal struct EstonianReadCompletionTests {
  private typealias Fixture = EstonianEidTestFixture

  @Test("An absent EF.D003 remains absent when the other SELECT encoding is unsupported")
  internal func absentLegacyFile() throws {
    for (first, second) in [("6A82", "6A86"), ("6A86", "6A82")] {
      let channel = ScriptedChannel([
        ("00A4000C", "9000"),
        ("00A4020C02D003", first),
        ("00A4000C02D003", second),
        ("00A4000C", "9000"),
        ("00A4010C025000", "9000"),
        ("00A4020C025007", "9000"),
        ("00B000000A", "4141303030303030316282"),
      ])
      let session = CardOperations(channel: channel, numbering: .estonian2018)
      let number = try session.readEstonian2018DocumentNumber()
      #expect(number.value == "AA0000001")
      #expect(channel.isExhausted)
    }
  }

  @Test("A missing primary certificate permits the re-keyed file")
  internal func absentPrimaryCertificate() throws {
    let channel = ScriptedChannel([
      ("00A4000C", "9000"), ("00A4010C02ADF1", "9000"),
      ("00A4020C023401", "6A82"), ("00A4000C023401", "6A86"),
      ("00A4000C", "9000"), ("00A4010C02ADF1", "9000"),
      ("00A4020C023402", "9000"), ("00B0000080", "30030201019000"),
    ])
    let session = CardOperations(channel: channel, numbering: .estonian2018)
    let object = try session.readEstonian2018Certificate(.authentication)
    #expect(object == WireHex.data("3003020101"))
    #expect(channel.isExhausted)
  }

  @Test("An empty over-length response only permits an exact read of the same selected file")
  internal func exactDocumentNumber() throws {
    let exact = [
      ("00A4000C", "9000"), ("00A4020C02D003", "9000"),
      ("00B0000080", "6282"), ("00B0000000", "6282"),
      ("00B000000B", "5A094141303030303030319000"),
    ]
    for eof in ["6282", "6B00"] {
      let channel = ScriptedChannel(exact + [("00B0000B01", eof)])
      let session = CardOperations(channel: channel, numbering: .estonian2018)
      let result = try session.readEstonian2018DocumentNumber()
      #expect(result.value == "AA0000001")
      #expect(channel.isExhausted)
    }
    for trailing in ["9000", "009000", "006282"] {
      let channel = ScriptedChannel(exact + [("00B0000B01", trailing)])
      let session = CardOperations(channel: channel, numbering: .estonian2018)
      #expect(throws: CardOperationError.tokenInfoMalformed) {
        _ = try session.readEstonian2018DocumentNumber()
      }
      #expect(channel.isExhausted)
    }
  }

  @Test("Neither certificate profile can return a prefix as the complete DER object")
  internal func truncatedCertificate() {
    // A long-form SEQUENCE declaring 256 content bytes, cut at a full
    // first chunk. Only the header and the first part of the content arrive.
    let header = WireHex.data("30820100")
    let first = header + Data(count: ReadChunkLength.plain.count - header.count)
    let read = [
      (WireHex.data("00B0000080"), first + Fixture.status(.success)),
      (WireHex.data("00B0008080"), Fixture.status(.endOfFile)),
    ]
    let success = Fixture.status(.success)
    let select = (Fixture.selectApp, success)
    let legacy = ScriptedChannel(
      wire: [
        (Fixture.selectRoot2018, success), (Fixture.selectAwp, success),
        (Fixture.selectEf(.estonian2018AuthCertificate), success),
      ] + read)
    let current = ScriptedChannel(
      wire: [
        select, (Fixture.selectEf(.objectDirectory), Fixture.status(.fileNotFound)),
        (WireHex.data("00A4080C04ADF13411"), success),
      ] + read + [select])
    let previous = CardOperations(channel: legacy, numbering: .estonian2018)
    let latest = CardOperations(channel: current, numbering: .estonian2025)
    let truncated = CardOperationError.readFailed(.truncatedObject)
    #expect(throws: truncated) { _ = try previous.readEstonian2018Certificate(.authentication) }
    #expect(throws: truncated) { _ = try latest.readEstonian2025Certificate(.authentication) }
    #expect(legacy.isExhausted)
    #expect(current.isExhausted)
  }

  @Test("A refused directory is retried in full before any default key or certificate is chosen")
  internal func discoveryMustFinish() throws {
    let success = Fixture.status(.success)
    let app = (Fixture.selectApp, success)
    let read = WireHex.data("00B0000080")
    let discovery = Fixture.estonian2025DiscoveryExchanges(plainRead: read)
    for file in [Fixture.certificateDirectoryFile, Fixture.privateKeyDirectoryFile] {
      let selection = Fixture.selectEf(file)
      let untilFile = discovery.prefix { command, _ in command != selection }
      try #require(untilFile.count < discovery.count)
      let failure = StatusWord.securityNotSatisfied
      var script = [app] + Array(untilFile)
      script += [(selection, success), (read, Fixture.status(failure)), app]
      script += [app] + discovery
      let path = WireHex.data("00A4080C04ADF13412")
      script += [(path, success), (read, Fixture.syntheticAuthCertDer + success), app]
      let channel = ScriptedChannel(wire: script)
      let session = CardOperations(channel: channel, numbering: .estonian2025)
      #expect(throws: CardOperationError.readFailed(.unexpectedStatus(failure))) {
        _ = try session.readEstonian2025Certificate(.authentication)
      }
      let result = try session.readEstonian2025Certificate(.authentication)
      #expect(result == Fixture.syntheticAuthCertDer)
      #expect(channel.isExhausted)
    }
  }

  @Test("An empty qualified file can be read from the QSCD application")
  internal func emptyQualifiedFile() throws {
    let success = Fixture.status(.success)
    let app = (Fixture.selectApp, success)
    let read = WireHex.data("00B0000080")
    let certificate = Fixture.syntheticSignCertDer
    let channel = ScriptedChannel(wire: [
      app, (Fixture.selectEf(.objectDirectory), Fixture.status(.fileNotFound)),
      (WireHex.data("00A4080C04ADF23421"), success), (read, success),
      (WireHex.data("00A4040C1051534344204170706C69636174696F6E"), success),
      (WireHex.data("00A4020C023421"), success), (read, certificate + success), app,
    ])
    let session = CardOperations(channel: channel, numbering: .estonian2025)
    let result = try session.readEstonian2025Certificate(.qualifiedSignature)
    #expect(result == certificate)
    #expect(channel.isExhausted)
  }

  @Test("A failed restoration cannot hide the original refusal")
  internal func originalReason() {
    let select = "00A4040C0CA000000063504B43532D3135"
    let channel = ScriptedChannel([
      (select, "9000"), ("00A4080C04DFDD5007", "9000"),
      ("00B000000A", "6982"), (select, "6A82"),
    ])
    let session = CardOperations(channel: channel, numbering: .estonian2025)
    #expect(throws: CardOperationError.readFailed(.unexpectedStatus(.securityNotSatisfied))) {
      _ = try session.readEstonian2025DocumentNumber()
    }
    #expect(channel.isExhausted)
  }
}
