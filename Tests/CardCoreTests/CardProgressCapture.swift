// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import os

/// Captures events from one synthetic card operation, in order.
internal struct CardProgressCapture: Sendable {
  internal static let handshake: [CardOperationProgress] = [
    .pace(.nonce), .pace(.mapping), .pace(.agreement), .pace(.confirmation),
  ]

  private let recorded = OSAllocatedUnfairLock(initialState: [CardOperationProgress]())

  internal var events: [CardOperationProgress] {
    recorded.withLock { $0 }
  }

  internal func run<Value>(_ work: () throws -> Value) rethrows -> Value {
    try CardOperationProgress.$observer.withValue(
      { event in
        recorded.withLock { $0.append(event) }
      }, operation: work)
  }
}
