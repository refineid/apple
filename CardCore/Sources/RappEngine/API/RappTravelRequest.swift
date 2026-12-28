// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A one-operation disclosure, independent of login and signing (§9.4).
public struct RappTravelRequest: Equatable, Sendable {
  /// The independently selectable document fields in §9.4.
  public struct Fields: OptionSet, Sendable {
    /// The DG2 facial image.
    public static let portrait = Self(rawValue: 1)
    private static let signatureMask: UInt64 = 2
    /// The displayed DG7 signature image, when present.
    public static let signature = Self(rawValue: signatureMask)
    private static let holderNameMask: UInt64 = 4
    /// The holder name from DG1.
    public static let holderName = Self(rawValue: holderNameMask)
    private static let documentNumberMask: UInt64 = 8
    /// The document number from DG1.
    public static let documentNumber = Self(rawValue: documentNumberMask)
    /// The selection used when opening an existing identity.
    public static let images: Fields = [.portrait, .signature]
    /// Every field supported by a standalone scan.
    public static let all: Fields = [.images, .holderName, .documentNumber]
    /// The wire field mask.
    public let rawValue: UInt64
    /// Creates a mask for validation by the request initializer.
    public init(rawValue: UInt64) { self.rawValue = rawValue }

  }

  /// The exact fields for which consent is requested.
  public let fields: Fields
  /// The required live leaf fingerprint, absent for standalone scans.
  public let certificate: RappCertificateFingerprint?

  internal var payload: [String: WireValue] {
    var values: [String: WireValue] = ["fields": .unsigned(fields.rawValue)]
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
    guard let value = Self(fields: Fields(rawValue: mask), certificate: binding) else {
      throw CardOperationError.invalidField(field: "fields")
    }
    return value
  }
  internal func admitted(by status: RappCardStatus?) -> Bool {
    guard let status, status.travel else { return false }
    guard let certificate else { return true }
    return status.card == .present(certificate)
  }

}
