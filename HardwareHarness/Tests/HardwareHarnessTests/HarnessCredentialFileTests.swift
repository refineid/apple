// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import HardwareHarnessLib
import Testing

@Suite("HarnessCredentialFile")
internal struct HarnessCredentialFileTests {
  @Test("Derives a distinct same-length alternate PIN and wraps digit 9 to 0")
  internal func alternatePinDerivationWrapsCleanly() throws {
    let fromNormal = try #require(HarnessCredentialFile.deriveAlternatePin(from: "1234"))
    #expect(fromNormal == "1235")

    let fromNine = try #require(HarnessCredentialFile.deriveAlternatePin(from: "1239"))
    #expect(fromNine == "1230")

    #expect(HarnessCredentialFile.deriveAlternatePin(from: "") == nil)
    #expect(HarnessCredentialFile.deriveAlternatePin(from: "12a4") == nil)
  }

  @Test("Reads trimmed digits from file and never leaks invalid contents in errors")
  internal func fileLoadingTrimsAndRedactsErrors() throws {
    let tempDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("refineid-harness-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDirectory) }

    let validFile = tempDirectory.appendingPathComponent("can.txt")
    try "654321\n".write(to: validFile, atomically: true, encoding: .utf8)
    _ = try HarnessCredentialFile.loadCardAccessNumber(fromPath: validFile.path)

    let invalidSentinel = "SECRET999BAD"
    let invalidFile = tempDirectory.appendingPathComponent("bad.txt")
    try invalidSentinel.write(to: invalidFile, atomically: true, encoding: .utf8)

    do {
      _ = try HarnessCredentialFile.loadPin1Entry(fromPath: invalidFile.path)
      Issue.record("Expected invalid credential file error")
    } catch let error as HarnessError {
      #expect(error == .invalidCredentialFile(role: "PIN1"))
      #expect(!error.description.contains(invalidSentinel))
      #expect(!error.description.contains("\(invalidSentinel.count)"))
    }
  }
}
