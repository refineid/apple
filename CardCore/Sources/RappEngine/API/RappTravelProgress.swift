// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Bytes retained from the selected files, including their headers exactly once (§9.4).
public struct RappTravelProgress: Equatable, Sendable {
  private static let maximum = 16_777_216
  /// Distinct retained file bytes so far.
  public let accepted: Int
  /// The fixed length of all selected files.
  public let total: Int

  /// Rejects an invalid total or a count beyond it.
  public init?(accepted: Int, total: Int) {
    guard (1...Self.maximum).contains(total), (0...total).contains(accepted) else { return nil }
    self.accepted = accepted
    self.total = total
  }

  internal static func decode(_ body: [String: WireValue]) throws -> TypedMessage {
    var fields = body
    let identifier = try takeOperationIdentifier(&fields, "operation_id")
    guard try takeOperationText(&fields, "event") == "travel_read",
      let count = Int(exactly: try takeOperationUnsigned(&fields, "accepted")),
      let length = Int(exactly: try takeOperationUnsigned(&fields, "total")),
      let value = Self(accepted: count, total: length), fields.isEmpty
    else { throw CardOperationError.invalidField(field: "travel_read") }
    return .travelProgress(identifier, value)
  }

  internal func follows(_ previous: Self?) -> Bool {
    guard let previous else { return true }
    return previous.total == total && previous.accepted < accepted
  }

  internal func body(_ identifier: RappOperationIdentifier) -> [String: WireValue] {
    [
      "operation_id": .bytes(identifier.bytes), "event": .text("travel_read"),
      "accepted": .unsigned(UInt64(accepted)), "total": .unsigned(UInt64(total)),
    ]
  }

}
