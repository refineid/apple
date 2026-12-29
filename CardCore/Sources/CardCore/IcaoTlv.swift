// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A bounded cursor over the definite-length BER records in ICAO Doc 9303-10.
///
/// Each nested reader sees only the value of its enclosing record.
internal struct IcaoTlv {
  internal enum RecordError: Error {
    case malformed
    case missingFirstRecord
  }

  private var remaining: Data

  internal var isEmpty: Bool { remaining.isEmpty }

  internal init(_ bytes: Data) {
    remaining = bytes
  }

  /// A whole document group or template containing exactly one field.
  internal static func exact(_ bytes: Data, tag: Tag) -> Data? {
    var fields = Self(bytes)
    guard let value = fields.take(tag), fields.isEmpty else { return nil }
    return value
  }

  /// Both DG2 and DG7 prefix the list with a positive one-octet count.
  ///
  /// Only the first value is displayed, but the complete list must fit.
  internal func firstRecord(_ tag: Tag) throws(RecordError) -> Data {
    var fields = self
    guard let count = fields.take(.count), count.count == 1,
      let total = count.first, total > 0
    else { throw .malformed }
    guard let first = fields.take(tag) else { throw .missingFirstRecord }
    for _ in 1..<total {
      guard fields.take(tag) != nil else { throw .malformed }
    }
    guard fields.isEmpty else { throw .malformed }
    return first
  }

  /// Match the exact identifier before reading its length.
  ///
  /// A failed read leaves the cursor untouched, including when the
  /// length extends past the parent.
  internal mutating func take(_ tag: Tag) -> Data? {
    var rest = remaining
    if tag.rawValue > UInt8.max {
      guard rest.popFirst() == UInt8(tag.rawValue >> UInt8.bitWidth) else { return nil }
    }
    guard rest.popFirst() == UInt8(truncatingIfNeeded: tag.rawValue),
      let first = rest.popFirst()
    else { return nil }

    var length = Int(first)
    if first & BerValues.longFormFlag != 0 {
      let octets = Int(first & BerValues.longFormCountMask)
      guard (1...BerValues.longFormMaximumOctets).contains(octets),
        rest.count >= octets
      else { return nil }
      length = rest.prefix(octets).reduce(0) { ($0 << UInt8.bitWidth) | Int($1) }
      rest = rest.dropFirst(octets)
    }
    guard length <= rest.count else { return nil }
    remaining = rest.dropFirst(length)
    return rest.prefix(length)
  }
}
