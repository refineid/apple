// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// A typed scripted `CardChannel` matching exact APDU command/response pairs
/// assembled from domain types and named constants (no hand-typed hex).
internal final class TypedScriptedChannel: CardChannel {
  internal struct UnexpectedRequest: Error {}

  private var script: [(request: FineidTestVector, response: ResponseApdu)]

  internal var readChunkLength: ReadChunkLength { .plain }

  internal var isExhausted: Bool { script.isEmpty }

  internal init(exchanges: [(CommandApdu, ResponseApdu)]) {
    script = exchanges.map { (.command($0.0), $0.1) }
  }

  /// Keep the activation proof and the commands that depend on it in one sequence.
  internal convenience init(
    activated numbering: CredentialReferenceSet, _ actions: [(FineidTestVector, ResponseApdu)]
  ) throws {
    try self.init(activated: numbering)
    script.append(contentsOf: actions)
  }

  /// Discovery and read-only activation evidence precede any credential vector.
  internal convenience init(activated numbering: CredentialReferenceSet) throws {
    try #require(numbering == .citizen || numbering == .organization)
    let card = VirtualIDCard.Scenario.activatedReader.snapshot.card
    var evidence: [(CommandApdu, ResponseApdu)] = []
    if numbering == .organization {
      evidence.append(
        (
          .readRetryCounter(role: .pin1, references: .citizen), .status(.referenceDataNotFound)
        ))
    }
    try evidence.append(
      (
        .readRetryCounter(role: .pin1, references: numbering), .pinStatus(card.pin1)
      ))
    evidence.append(
      (
        .readCredentialAttributes(role: .pin1, references: numbering), .pinChangeRecord(card.pin1)
      ))
    evidence.append(
      (
        .readCredentialAttributes(role: .pin2, references: numbering), .pinChangeRecord(card.pin2)
      ))
    self.init(exchanges: evidence)
  }

  /// An elementary file that fits in one plain response.
  internal convenience init(file: FileIdentifier, contents: Data) throws {
    let start = try #require(ReadOffset(value: .zero))
    let chunk = try #require(ExpectedResponseLength(count: ReadChunkLength.plain.count))
    try #require(contents.count < chunk.count)
    self.init(exchanges: [
      (.selectElementaryFile(file), .selectedFile),
      (
        .readBinary(offset: start, expectedLength: chunk),
        ResponseApdu(payload: contents, statusWord: .success)
      ),
    ])
  }

  /// Replay the read-only status commands of a virtual citizen card.
  ///
  /// PIN probes return a status word. The PUK counter is a container attribute.
  internal convenience init(citizenProbes scenario: VirtualIDCard.Scenario) throws {
    let card = scenario.snapshot.card
    try #require(card.cardPresent && card.profile == .finnishCitizen)
    let puk = try #require(RetryCount(attemptsRemaining: card.puk.attemptsRemaining))
    try self.init(exchanges: [
      (.readRetryCounter(role: .pin1, references: .citizen), .pinStatus(card.pin1)),
      (.readRetryCounter(role: .pin2, references: .citizen), .pinStatus(card.pin2)),
      (.readCredentialAttributes(role: .puk, references: .citizen), .pukAttributes(puk)),
    ])
  }

  internal func transmit(_ payload: Data) throws -> Data {
    guard let next = script.first, next.request.encoded == payload else {
      Issue.record("Unexpected card command")
      throw UnexpectedRequest()
    }
    script.removeFirst()
    return next.response.fixtureBytes
  }
}
