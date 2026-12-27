// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// A typed scripted `CardChannel` matching exact APDU command/response pairs
/// assembled from domain types and named constants (no hand-typed hex).
internal final class TypedScriptedChannel: CardChannel {
  internal struct UnexpectedRequest: Error {}

  private var script: [(request: Data, response: Data)]

  internal var readChunkLength: ReadChunkLength { .plain }

  internal var isExhausted: Bool { script.isEmpty }

  internal init(_ script: [(Data, Data)]) {
    self.script = script.map { pair in (request: pair.0, response: pair.1) }
  }

  internal convenience init(exchanges: [(CommandApdu, ResponseApdu)]) {
    self.init(exchanges.map { ($0.0.encoded, $0.1.fixtureBytes) })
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
    guard let next = script.first, next.request == payload else {
      Issue.record("unexpected transmit: \(payload.count) bytes")
      throw UnexpectedRequest()
    }
    script.removeFirst()
    return next.response
  }
}
