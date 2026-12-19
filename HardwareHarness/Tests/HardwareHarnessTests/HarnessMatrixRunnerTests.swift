// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import HardwareHarnessLib
import Testing

@Suite("HarnessMatrixRunner")
internal struct HarnessMatrixRunnerTests {
  fileprivate final class ScriptedCardChannel: CardChannel, @unchecked Sendable {
    private let handler: (Data) throws -> Data

    fileprivate var readChunkLength: ReadChunkLength {
      .plain
    }

    fileprivate init(handler: @escaping (Data) throws -> Data) {
      self.handler = handler
    }

    fileprivate func transmit(_ payload: Data) throws -> Data {
      try handler(payload)
    }
  }

  fileprivate struct MockOpener: HarnessSessionOpener {
    fileprivate let answerToReset: Data?
    private let channel: ScriptedCardChannel

    fileprivate init(answerToReset: Data?, channel: ScriptedCardChannel) {
      self.answerToReset = answerToReset
      self.channel = channel
    }

    fileprivate func withSession<Value>(
      resetOnExit: Bool,
      _ body: (any CardChannel) throws -> Value
    ) throws -> Value {
      _ = resetOnExit
      return try body(channel)
    }

    fileprivate func withForcedT0Session<Value>(
      _ body: (any CardChannel) throws -> Value
    ) throws -> Value {
      try body(channel)
    }
  }

  @Test("Travel document summary never exposes raw MRZ text")
  internal func travelDocumentSummaryRedactsMrz() {
    let summary = HarnessTravelDocumentSummary(
      hasMrz: true,
      portraitByteCount: 6,
      portraitFormat: "jpeg",
      signatureByteCount: nil,
      signatureFormat: nil,
      sodByteCount: 6,
      dataGroups: [.dg1, .dg2, .dg14, .dg15],
      chipAuthenticationLabel: "verified(CA-ECDH-AES-256)",
      activeAuthenticationLabel: "verified(sha256,222B)",
      mrzFormatLabel: "TD3",
      sodIntegrityLabel: "verified(4dgs)"
    )

    let line = summary.formattedLine()
    #expect(line.contains("DG1=present(TD3)"))
    #expect(line.contains("DG2=6B(jpeg)"))
    #expect(line.contains("SOD=6B[DG1,DG2,DG14,DG15]"))
    #expect(line.contains("SODHashes=verified(4dgs)"))
    #expect(line.contains("CA=verified(CA-ECDH-AES-256)"))
    #expect(line.contains("AA=verified(sha256,222B)"))
    #expect(!line.contains("HOLDER"))
    #expect(!line.contains("TESTNAME"))
    #expect(!line.contains("9999999999"))
  }

  @Test("EstEID 2025 EF.5007 verification masks document number in output")
  internal func estonianDocumentNumberIsMasked() throws {
    let secretDocNumber = "AA0123456"
    let channel = ScriptedCardChannel { apdu in
      if apdu.count >= 2, apdu[1] == 0xA4 {
        return Data([0x90, 0x00])
      }
      if apdu.count >= 5, apdu[1] == 0xB0 {
        let offset = (Int(apdu[2]) << 8) | Int(apdu[3])
        if offset == 0 {
          return Data(secretDocNumber.utf8) + Data([0x62, 0x82])
        }
        return Data([0x62, 0x82])
      }
      return Data([0x90, 0x00])
    }

    let summary = try HarnessCardActions.verifyEstonian2025DocumentNumberPresence(
      over: CardOperations(channel: channel)
    )
    #expect(summary.contains("EF.5007 present"))
    #expect(!summary.contains(secretDocNumber))
  }

  @Test("Report formatter tallies pass and fail counts cleanly")
  internal func formatsMatrixReport() {
    let report = HarnessStepResult.formatReport(
      title: "FINEID Gemalto S4-1 v3.1 [contact]",
      results: [
        HarnessStepResult(name: "contact.inspect", passed: true, detail: "numbering=citizen"),
        HarnessStepResult(name: "contact.t0Fallback", passed: false, detail: "session failed"),
      ]
    )
    #expect(report.contains("[PASS] contact.inspect"))
    #expect(report.contains("[FAIL] contact.t0Fallback"))
    #expect(report.contains("Result: FAIL (1/2 steps passed)"))
  }

  @Test("Contact T=0 fallback step executes forced T=0 session on Gemalto ATR")
  internal func gemaltoContactMatrixExercisesT0Fallback() {
    let gemaltoAtr = Data([
      0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8,
      0x65, 0xB0, 0x85, 0x04, 0x02, 0x1B, 0x12, 0x00,
      0xF6, 0x82, 0x90, 0x00,
    ])
    let channel = ScriptedCardChannel { apdu in
      if apdu.count >= 2, apdu[1] == 0x20 {
        return Data([0x63, 0xC5])
      }
      return Data([0x90, 0x00])
    }
    let opener = MockOpener(answerToReset: gemaltoAtr, channel: channel)
    let results = HarnessMatrixRunner.run(
      profile: .gemaltoS41V31,
      interface: .contact,
      opener: opener,
      credentials: HarnessCredentialSet(),
      allowDestructive: false
    )
    let t0Step = results.first { $0.name == "contact.t0Fallback" }
    #expect(t0Step?.passed == true)
    #expect(t0Step?.detail.contains("T=0 session succeeded") == true)
  }
}
