// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A one-operation disclosure, independent of login and signing (§9.4).
public struct RappTravelRequest: Equatable, Sendable {
  /// The independently selectable document fields in §9.4.
  public struct Fields: OptionSet, Sendable {
    /// The DG2 facial image.
    public static let portrait = Self(rawValue: 1)
    private static let signatureMask: UInt16 = 2
    /// The displayed DG7 signature image, when present.
    public static let signature = Self(rawValue: signatureMask)
    /// A selection restricted to images.
    public static let images: Fields = [.portrait, .signature]
    /// All ten structured details from DG1.
    public static let details = RappTravelDetail.allCases.reduce(into: Self()) { fields, detail in
      fields.formUnion(detail.selection)
    }
    /// All details and images.
    public static let all: Fields = [.images, .details]
    /// The wire field mask.
    public let rawValue: UInt16
    /// Creates a mask for validation by the request initializer.
    public init(rawValue: UInt16) { self.rawValue = rawValue }

  }

  /// The exact fields for which consent is requested.
  public let fields: Fields
  /// The required live leaf fingerprint, absent for standalone scans.
  public let certificate: RappCertificateFingerprint?

  internal var payload: [String: WireValue] {
    var values: [String: WireValue] = ["fields": .unsigned(UInt64(fields.rawValue))]
    if let certificate { values["certificate_fingerprint"] = .bytes(certificate.digest) }
    return values
  }

  /// Rejects an empty selection and unregistered bits.
  public init?(fields: Fields, certificate: RappCertificateFingerprint? = nil) {
    guard !fields.isEmpty, fields.isSubset(of: .all) else { return nil }
    self.fields = fields
    self.certificate = certificate
  }

  internal static func take(_ body: inout [String: WireValue]) throws -> Self {
    let mask = try takeOperationUnsigned(&body, "fields")
    var binding: RappCertificateFingerprint?
    if body["certificate_fingerprint"] != nil {
      let bytes = try takeOperationBytes(&body, "certificate_fingerprint")
      guard let valid = RappCertificateFingerprint(received: bytes) else {
        throw CardOperationError.invalidField(field: "certificate_fingerprint")
      }
      binding = valid
    }
    guard let bits = UInt16(exactly: mask),
      let value = Self(fields: Fields(rawValue: bits), certificate: binding)
    else {
      throw CardOperationError.invalidField(field: "fields")
    }
    return value
  }

  /// Both peers use this precedence for admission and withdrawal (RAPP 9.4).
  internal func unavailable(on status: RappCardStatus?) -> ProxyFailure? {
    guard let status else { return .requestInvalidOrUnsupported }
    if let certificate, status.card != .present(certificate) { return .cardError }
    return status.offersTravel(matching: certificate) ? nil : .requestInvalidOrUnsupported
  }
}
