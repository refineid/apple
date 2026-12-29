// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A minimally encoded INTEGER in a SecurityInfo (X.690 sections 8.3.1-2).
///
/// A signed value outside the local range can still be valid ASN.1. Keep
/// it distinct from a missing field or a malformed encoding so each protocol
/// can decide whether to skip the entry or reject it.
internal struct SecurityInfoInteger {
  internal let nonnegative: Int?

  internal init?(content: Data) {
    guard let first = content.first else { return nil }
    if let second = content.dropFirst().first {
      let nextIsNegative = second & DerValues.signBitMask != 0
      if first == 0 && !nextIsNegative || first == UInt8.max && nextIsNegative {
        return nil
      }
    }
    guard first & DerValues.signBitMask == 0, content.count <= MemoryLayout<Int>.size else {
      nonnegative = nil
      return
    }
    nonnegative = content.reduce(0) { ($0 << UInt8.bitWidth) | Int($1) }
  }
}
