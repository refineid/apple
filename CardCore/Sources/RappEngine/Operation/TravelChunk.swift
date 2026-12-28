// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One bounded fragment of a single encoded image (§9.4).
internal struct TravelChunk: Equatable {
  internal enum Field: String {
    case portrait = "portrait"
    case signature = "signature"
  }

  internal static let maximum = 1_048_576
  internal static let block = 8_192
  internal let identifier: RappOperationIdentifier
  internal let field: Field
  internal let offset: Int
  internal let total: Int
  internal let data: Data

  internal var body: [String: WireValue] {
    [
      "operation_id": .bytes(identifier.bytes), "field": .text(field.rawValue),
      "offset": .unsigned(UInt64(offset)), "total": .unsigned(UInt64(total)), "data": .bytes(data),
    ]
  }

  internal init(body: [String: WireValue]) throws {
    var fields = body
    identifier = try takeOperationIdentifier(&fields, "operation_id")
    guard let decodedField = Field(rawValue: try takeOperationText(&fields, "field")),
      let decodedOffset = Int(exactly: try takeOperationUnsigned(&fields, "offset")),
      let decodedTotal = Int(exactly: try takeOperationUnsigned(&fields, "total")),
      (1...Self.maximum).contains(decodedTotal), decodedOffset < decodedTotal,
      decodedOffset.isMultiple(of: Self.block)
    else { throw CardOperationError.invalidField(field: "travel.chunk") }
    data = try takeOperationBytes(&fields, "data")
    guard data.count == min(Self.block, decodedTotal - decodedOffset), fields.isEmpty else {
      throw CardOperationError.invalidField(field: "data")
    }
    self.offset = decodedOffset
    self.total = decodedTotal
    self.field = decodedField
  }

  private init(identifier: RappOperationIdentifier, field: Field, image: Data, offset: Int) {
    self.identifier = identifier
    self.field = field
    self.offset = offset
    self.total = image.count
    self.data = Data(image.dropFirst(offset).prefix(Self.block))
  }

  internal static func messages(
    _ identifier: RappOperationIdentifier, field: Field, image: Data?
  ) -> [TypedMessage] {
    guard let image else { return [] }
    return stride(from: 0, to: image.count, by: block).map { start in
      .travelChunk(Self(identifier: identifier, field: field, image: image, offset: start))
    }
  }
}
