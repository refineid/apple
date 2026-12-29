// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Final response lengths, checked independently of the received fragments (§9.4).
internal struct TravelManifest: Equatable, Sendable {
  private static let availabilityKey = "signature_available"
  internal let portrait: Int?
  internal let signature: Int?
  internal let signatureAvailability: RappTravelResult.SignatureAvailability?
  internal let details: [RappTravelDetail: String]

  internal var body: [String: WireValue] {
    var map: [String: WireValue] = ["verification": .text("sod_hashes")]
    if let portrait { map["portrait"] = .unsigned(UInt64(portrait)) }
    if let signature { map["signature"] = .unsigned(UInt64(signature)) }
    if let signatureAvailability {
      map[Self.availabilityKey] = .boolean(signatureAvailability == .available)
    }
    for (field, value) in details { map[field.key] = .text(value) }
    return map
  }

  internal init(
    portrait: Int?,
    signature: Int?,
    signatureAvailability: RappTravelResult.SignatureAvailability?,
    details: [RappTravelDetail: String]
  ) throws {
    guard
      [portrait, signature].compactMap(\.self).allSatisfy({ (1...TravelChunk.maximum).contains($0) }
      ),
      details.allSatisfy({ $0.key.accepts($0.value) })
    else { throw CardOperationError.invalidField(field: "response") }
    self.portrait = portrait
    self.signature = signature
    self.signatureAvailability = signatureAvailability
    self.details = details
  }

  internal static func take(_ fields: inout [String: WireValue]) throws -> Self {
    guard try takeOperationText(&fields, "verification") == "sod_hashes" else {
      throw CardOperationError.invalidField(field: "verification")
    }
    var availability: RappTravelResult.SignatureAvailability?
    if let value = fields.removeValue(forKey: availabilityKey) {
      guard case .boolean(let listed) = value else {
        throw CardOperationError.invalidField(field: availabilityKey)
      }
      availability = listed ? .available : .unavailable
    }
    var items: [RappTravelDetail: String] = [:]
    for field in RappTravelDetail.allCases where fields[field.key] != nil {
      items[field] = try takeOperationText(&fields, field.key)
    }
    return try Self(
      portrait: size(&fields, "portrait"), signature: size(&fields, "signature"),
      signatureAvailability: availability, details: items)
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
    return (signatureAvailability != nil) == (fields == .details)
      && (portrait != nil) == fields.contains(.portrait)
      && (signature == nil || fields.contains(.signature))
      && RappTravelDetail.allCases.allSatisfy { field in
        if details[field] != nil { return fields.contains(field.selection) }
        return field.optional || !fields.contains(field.selection)
      }
  }

}
