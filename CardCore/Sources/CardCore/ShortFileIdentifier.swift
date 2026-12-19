// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// An ISO/IEC 7816-4 short file identifier, `1...30`.
///
/// READ BINARY addressed by short file identifier carries the identifier in
/// P1 (`80 | SFI`) and an eight-bit offset in P2, unlike the direct form whose
/// fifteen bits span P1 and P2 (``ReadOffset``). Keeping the two as distinct
/// types is what stops a short-file offset past 255 from carrying into the
/// identifier bits (ISO/IEC 7816-4 section 11.2.3).
public struct ShortFileIdentifier: Equatable, Sendable {
  /// EF.DG1: machine readable zone (SFI 1).
  public static let machineReadableZone = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup1
  )

  /// EF.DG2: encoded face (SFI 2).
  public static let encodedFace = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup2
  )

  /// EF.DG7: displayed signature (SFI 7).
  public static let displayedSignature = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup7
  )

  /// EF.DG11: additional personal details (SFI 11).
  public static let additionalPersonalDetails = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup11
  )

  /// EF.DG12: additional document details (SFI 12).
  public static let additionalDocumentDetails = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup12
  )

  /// EF.DG14: security options (SFI 14).
  public static let securityOptions = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup14
  )

  /// EF.DG15: Active Authentication public key (SFI 15).
  public static let activeAuthenticationKey = Self(
    validated: TravelDocumentValues.shortFileIdDataGroup15
  )

  /// EF.SOD: document security object (SFI 29).
  public static let securityObject = Self(
    validated: TravelDocumentValues.shortFileIdSecurityObject
  )

  /// The identifier value.
  public let value: UInt8

  /// Refuses zero and anything above thirty.
  public init?(value: UInt8) {
    guard value >= 1, value <= TravelDocumentValues.shortFileIdMaximum else { return nil }
    self.value = value
  }

  private init(validated value: UInt8) {
    self.value = value
  }
}
