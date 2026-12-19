// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Typed ICAO Doc 9303 Machine Readable Zone parsed from `EF.DG1`.
///
/// Supports both TD1 (90 characters, 3 x 30, national ID cards) and TD3
/// (88 characters, 2 x 44, passports) with full ICAO Doc 9303 Part 3
/// weighted mod-10 check-digit verification.
///
/// Conforms to `CustomReflectable` with an empty mirror so holder identity
/// fields never leak into diagnostic dumps.
public struct TravelDocumentMrz: CustomReflectable, Equatable, Sendable {
  /// Physical MRZ layout.
  public enum Format: Equatable, Sendable {
    /// TD1 (3 lines x 30 characters, 90 bytes): ID cards (ICAO Doc 9303 Part 5).
    case td1

    /// TD3 (2 lines x 44 characters, 88 bytes): passports (ICAO Doc 9303 Part 4).
    case td3
  }

  /// MRZ sex marker (ICAO Doc 9303 Part 3 section 4.5).
  public enum Sex: Equatable, Sendable {
    /// `F`.
    case female

    /// `M`.
    case male

    /// `<` (unspecified).
    case unspecified

    internal init?(mrzByte: UInt8) {
      switch mrzByte {
      case UInt8(ascii: "F"):
        self = .female

      case UInt8(ascii: "M"):
        self = .male

      case TravelDocumentValues.mrzFillerByte:
        self = .unspecified

      default:
        return nil
      }
    }
  }

  /// Physical MRZ format (`td1` or `td3`).
  public let format: Format

  /// Document type code trimmed of `<` fillers (for example `"ID"` or `"P"`).
  public let documentType: String

  /// Three-letter ICAO issuing-state code (for example `"FIN"`).
  public let issuingCountry: String

  /// Document number trimmed of `<` fillers.
  public let documentNumber: String

  /// Three-letter ICAO nationality code (for example `"FIN"`).
  public let nationality: String

  /// Transliterated surname with `<` fillers normalized to spaces.
  public let surname: String

  /// Transliterated given names with `<` fillers normalized to spaces.
  public let givenNames: String

  /// Date of birth in raw `YYMMDD` MRZ form.
  public let dateOfBirth: String

  /// Sex marker (`male`, `female`, or `unspecified`).
  public let sex: Sex

  /// Date of expiry in raw `YYMMDD` MRZ form.
  public let dateOfExpiry: String

  /// Optional data / personal number field trimmed of `<` fillers, when non-empty.
  public let optionalData: String?

  /// Empty mirror so personal identity fields are never printed by `dump`.
  public var customMirror: Mirror {
    Mirror(self, children: EmptyCollection())
  }

  /// Parses and check-digit-verifies a raw ASCII MRZ string from `EF.DG1`.
  ///
  /// Accepts TD1 (90 bytes) and TD3 (88 bytes) layouts. Returns nil if the
  /// length, character set, sex marker, or any ICAO Doc 9303 check digit is
  /// invalid.
  public init?(rawMrz: String) {
    let data = Data(rawMrz.utf8)
    guard data.allSatisfy({ MrzAccessKey.characterValue($0) != nil }) else {
      return nil
    }
    switch data.count {
    case TravelDocumentValues.mrzTd1Length:
      guard let parsed = Self.parseTd1(data) else { return nil }
      self = parsed

    case TravelDocumentValues.mrzTd3Length:
      guard let parsed = Self.parseTd3(data) else { return nil }
      self = parsed

    default:
      return nil
    }
  }

  internal init(
    format: Format,
    documentType: String,
    issuingCountry: String,
    documentNumber: String,
    nationality: String,
    surname: String,
    givenNames: String,
    dateOfBirth: String,
    sex: Sex,
    dateOfExpiry: String,
    optionalData: String?
  ) {
    self.format = format
    self.documentType = documentType
    self.issuingCountry = issuingCountry
    self.documentNumber = documentNumber
    self.nationality = nationality
    self.surname = surname
    self.givenNames = givenNames
    self.dateOfBirth = dateOfBirth
    self.sex = sex
    self.dateOfExpiry = dateOfExpiry
    self.optionalData = optionalData
  }
}
