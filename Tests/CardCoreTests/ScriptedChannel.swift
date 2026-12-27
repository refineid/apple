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

  /// Exact wire vectors are needed for credential-bearing commands and transport tests.
  internal init(wire: [(Data, Data)]) {
    script = wire
  }

  internal convenience init(_ script: [(String, String)]) {
    self.init(wire: script.map { (WireHex.data($0.0), WireHex.data($0.1)) })
  }

  internal func transmit(_ payload: Data) throws -> Data {
    guard let next = script.first, next.request == payload else {
      Issue.record("Unexpected card command")
      throw UnexpectedRequest()
    }
    script.removeFirst()
    return next.response
  }
}
