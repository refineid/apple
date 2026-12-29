// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct CertificateReadTests {
  /// An independent definite-length SEQUENCE with one OCTET STRING.
  ///
  /// The content length leaves a partial second READ BINARY response.
  private static let multiChunkObject = WireHex.data(
    "3081A50481A2" + String(repeating: "AB", count: 162))

  @Test("An invalid certificate header or a partial body cannot select another slot")
  internal func malformedCertificate() {
    for reply in [
      "ABABABAB9000", "CDCDCDCD9000", "EEFF9000", "12349000", "6C6D9000",
      "3082019000", "300402016282",
    ] {
      let channel = ScriptedChannel([
        ("00A4000C023F00", "9000"), ("00A4020C024336", "9000"), ("00B0000080", reply),
      ])
      #expect(throws: CardOperationError.readFailed(.truncatedObject)) {
        _ = try CardOperations(channel: channel).readCertificate(.issuing)
      }
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func authenticationLeafReadsUnderTheApplication() throws {
    // Auth leaf lives under the PKCS#15 application: select app, select
    // EF.4331, read to a short chunk. A tiny synthetic DER stands in.
    let der = "300A0408ABABABABABABABAB"
    let channel = ScriptedChannel([
      ("00A4040C0CA000000063504B43532D3135", "9000"),
      ("00A4020C024331", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.authentication)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func issuingCertificateReadsUnderTheMainFile() throws {
    // Issuer chain lives under MF: select MF, select EF.4336, read.
    let der = "30060404CDCDCDCD"
    let channel = ScriptedChannel([
      ("00A4000C023F00", "9000"),
      ("00A4020C024336", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.issuing)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func mainFileSelectFallsBackToSelectByName() throws {
    // First MF variant (P1=00) is refused; the by-name variant (P1=04)
    // is tried and succeeds.
    let der = "3004020200EE"
    let channel = ScriptedChannel([
      ("00A4000C023F00", "6A82"),
      ("00A4040C023F00", "9000"),
      ("00A4020C024334", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.root)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func elementaryFileSelectFallsBackToSelectByFileId() throws {
    // Under the app, the EF-under-DF variant (P1=02) is refused; the
    // by-file-id variant (P1=00) succeeds.
    let der = "300402021234"
    let channel = ScriptedChannel([
      ("00A4040C0CA000000063504B43532D3135", "9000"),
      ("00A4020C024331", "6A82"),
      ("00A4000C024331", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.authentication)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func absentSlotSurfacesAsSelectRejected() {
    // Both documented homes of the issuing CA - citizen EF.4336, then
    // organization EF.4333 (S4-2 v4.0 §4.6.6) - are tried before the
    // slot reports itself unprovisioned.
    let channel = ScriptedChannel([
      ("00A4000C023F00", "9000"),
      ("00A4020C024336", "6A82"),
      ("00A4000C024336", "6A82"),
      ("00A4000C023F00", "9000"),
      ("00A4020C024333", "6A82"),
      ("00A4000C024333", "6A82"),
    ])
    #expect(throws: CardOperationError.selectRejected(.fileNotFound)) {
      _ = try CardOperations(channel: channel).readCertificate(.issuing)
    }
  }

  @Test
  internal func organizationIssuingCertificateReadsFromEf4333() throws {
    // The organization card keeps its issuing CA in EF.4333 under the
    // main file (S4-2 v4.0 §4.6.6): the citizen home EF.4336 is
    // refused, the organization home answers.
    let der = "300604044A4A4A4A"
    let channel = ScriptedChannel([
      ("00A4000C023F00", "9000"),
      ("00A4020C024336", "6A82"),
      ("00A4000C024336", "6A82"),
      ("00A4000C023F00", "9000"),
      ("00A4020C024333", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.issuing)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func organizationSignatureLeafReadsUnderEsign() throws {
    // The organization card keeps the signature leaf under DF.ESIGN
    // (S4-2 v4.0 §4.6.22). Under the application the EF select is
    // refused honestly, but the select-by-identifier form answers
    // success for the absent file and the read then refuses with no
    // current file - the location loop must treat that as "not
    // here" and carry on to MF -> DF.ESIGN by name -> EF.4332.
    let der = "300804065B5B5B5B5B5B"
    let channel = ScriptedChannel([
      ("00A4040C0CA000000063504B43532D3135", "9000"),
      ("00A4020C024332", "6A82"),
      ("00A4000C024332", "9000"),
      ("00B0000080", "6986"),
      ("00A4000C023F00", "9000"),
      ("00A4040C06452E5349474E", "9000"),
      ("00A4020C024332", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.qualifiedSignature)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func esignDirectorySelectFallsBackToFileIdentifier() throws {
    // DF.ESIGN by its S4-2 v4.0 §4.6.21 name comes first - the
    // file-identifier variant can answer success without making the
    // directory current - and the identifier stays as the fallback
    // for a card that refuses selection by name.
    let der = "300402026C6D"
    let channel = ScriptedChannel([
      ("00A4040C0CA000000063504B43532D3135", "9000"),
      ("00A4020C024332", "6A82"),
      ("00A4000C024332", "6A82"),
      ("00A4000C023F00", "9000"),
      ("00A4040C06452E5349474E", "6A82"),
      ("00A4000C025016", "9000"),
      ("00A4020C024332", "9000"),
      ("00B0000080", der + "9000"),
    ])
    let read = try CardOperations(channel: channel)
      .readCertificate(.qualifiedSignature)
    #expect(read == WireHex.data(der))
    #expect(channel.isExhausted)
  }

  @Test
  internal func certificateProgressUsesTheDeclaredLengthAndOnlyAcceptedBytes() throws {
    let der = Self.multiChunkObject
    let first = der.prefix(ReadChunkLength.plain.count)
    let second = der.dropFirst(first.count)
    let success = WireHex.data("9000")
    let channel = ScriptedChannel(wire: [
      (WireHex.data("00A4040C0CA000000063504B43532D3135"), success),
      (WireHex.data("00A4020C024331"), success),
      (WireHex.data("00B0000080"), first + success),
      (WireHex.data("00B0008028"), second + success),
    ])
    let capture = CardProgressCapture()
    let read = try capture.run {
      try CardOperations(channel: channel).readCertificate(.authentication)
    }
    #expect(read == der)
    #expect(
      capture.events == [
        .certificate(accepted: first.count, total: der.count),
        .certificate(accepted: der.count, total: der.count),
      ])
    #expect(channel.isExhausted)
  }

  @Test
  internal func declaredMaximumLengthIsKnownBeforeTheLastChunk() {
    // The four-byte header and the 0x7FFC content bytes exactly fill direct addressing.
    let header = WireHex.data("30827FFC")
    let first = header + Data(count: ReadChunkLength.plain.count - header.count)
    let success = WireHex.data("9000")
    let channel = ScriptedChannel(wire: [
      (WireHex.data("00A4040C0CA000000063504B43532D3135"), success),
      (WireHex.data("00A4020C024331"), success),
      (WireHex.data("00B0000080"), first + success),
      (WireHex.data("00B0008080"), WireHex.data("6985")),
    ])
    let capture = CardProgressCapture()
    _ = try? capture.run { try CardOperations(channel: channel).readCertificate(.authentication) }
    #expect(
      capture.events == [
        .certificate(accepted: first.count, total: BinaryReadAssembler.maximumTotalLength)
      ])
    #expect(channel.isExhausted)
  }
  @Test("A contact certificate cannot end before its declared length")
  internal func shortFinalChunk() {
    let first = Self.multiChunkObject.prefix(ReadChunkLength.plain.count)
    let success = WireHex.data("9000")
    let channel = ScriptedChannel(wire: [
      (WireHex.data("00A4040C0CA000000063504B43532D3135"), success),
      (WireHex.data("00A4020C024331"), success),
      (WireHex.data("00B0000080"), first + success),
      (WireHex.data("00B0008028"), WireHex.data("AB6282")),
    ])
    #expect(throws: CardOperationError.readFailed(.truncatedObject)) {
      _ = try CardOperations(channel: channel).readCertificate(.authentication)
    }
    #expect(channel.isExhausted)
  }
}
