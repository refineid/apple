// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// A scripted `CardChannel`.
///
/// Each transmit must match the next expected request and returns its
/// scripted response. Any deviation fails the test - the script *is*
/// the expected physical transmit sequence, so these tests double as
/// transmit-count checks.
internal final class ScriptedChannel: CardChannel {
  internal struct UnexpectedRequest: Error {}

  private var script: [(request: Data, response: Data)]

  /// A scripted transport stands in for a reader: plain responses, plain
  /// chunk.
  internal var readChunkLength: ReadChunkLength {
    .plain
  }

  /// True when every scripted exchange was consumed.
  internal var isExhausted: Bool {
    script.isEmpty
  }

  internal init(_ script: [(String, String)]) {
    self.script = script.map { entry in
      (request: WireHex.data(entry.0), response: WireHex.data(entry.1))
    }
  }

  /// Positive evidence of completed activation, before any credential bytes.
  internal static func activated(_ numbering: CredentialReferenceSet) -> [(String, String)] {
    let resolution =
      numbering == .citizen
      ? [("0020001100", "63C5")] : [("0020001100", "6A88"), ("0020000300", "63C5")]
    let attributes = [CredentialRole.pin1, .pin2].map { role in
      let query = CommandApdu.readCredentialAttributes(role: role, references: numbering)
      let flag = EstonianEidTestFixture.pinChangedFlagResponse(changed: true)
      return (
        query.encoded.map { String(format: "%02X", $0) }.joined(),
        flag.map { String(format: "%02X", $0) }.joined() + "9000"
      )
    }
    return resolution + attributes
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
