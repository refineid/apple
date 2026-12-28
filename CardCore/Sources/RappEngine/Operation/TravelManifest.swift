// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Final response lengths, checked independently of the received fragments (§9.4).
internal struct TravelManifest: Equatable, Sendable {
  private static let nameLimit = 128
  private static let numberLimit = 32
  internal let portrait: Int?
  internal let signature: Int?
  internal let holderName: String?
  internal let documentNumber: String?

  internal var body: [String: WireValue] {
    var map: [String: WireValue] = ["verification": .text("sod_hashes")]
    if let portrait { map["portrait"] = .unsigned(UInt64(portrait)) }
    if let signature { map["signature"] = .unsigned(UInt64(signature)) }
    if let holderName { map["holder_name"] = .text(holderName) }
    if let documentNumber { map["document_number"] = .text(documentNumber) }
    return map
  }

  internal init(
    portrait: Int?, signature: Int?, holderName: String?, documentNumber: String?
  ) throws {
    guard
      [portrait, signature].compactMap(\.self).allSatisfy({ (1...TravelChunk.maximum).contains($0) }
      ),
      Self.valid(holderName, limit: Self.nameLimit),
      Self.valid(documentNumber, limit: Self.numberLimit)
    else { throw CardOperationError.invalidField(field: "response") }
    self.portrait = portrait
    self.signature = signature
    self.holderName = holderName
    self.documentNumber = documentNumber
  }

  private static func valid(_ text: String?, limit: Int) -> Bool {
    guard let text else { return true }
    return text.utf8.count <= limit && RappDisplayName(text) != nil
      && text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
  }

  internal static func take(_ fields: inout [String: WireValue]) throws -> Self {
    guard try takeOperationText(&fields, "verification") == "sod_hashes" else {
      throw CardOperationError.invalidField(field: "verification")
    }
    return try Self(
      portrait: size(&fields, "portrait"), signature: size(&fields, "signature"),
      holderName: fields["holder_name"] == nil ? nil : takeOperationText(&fields, "holder_name"),
      documentNumber: fields["document_number"] == nil
        ? nil : takeOperationText(&fields, "document_number"))
  }

  private static func size(_ fields: inout [String: WireValue], _ key: String) throws -> Int? {
    guard fields[key] != nil else { return nil }
    guard let count = Int(exactly: try takeOperationUnsigned(&fields, key)) else {
      throw CardOperationError.invalidField(field: key)
    }
    return count
  }
  internal func answers(_ request: RappTravelRequest) -> Bool {
    let fields = request.fields
    return (portrait != nil) == fields.contains(.portrait)
      && (signature == nil || fields.contains(.signature))
      && (holderName != nil) == fields.contains(.holderName)
      && (documentNumber != nil) == fields.contains(.documentNumber)
  }

}
