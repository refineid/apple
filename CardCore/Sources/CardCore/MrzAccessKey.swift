// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Machine Readable Zone (MRZ) access key for `PACE(MRZ)` (ICAO Doc 9303
/// Part 11 section 9.7.3).
///
/// Older biometric passports (for example Finnish passports issued before
/// 2023) carry no printed six-digit CAN and instead authenticate PACE using
/// the three second-line MRZ fields: document number, date of birth
/// (`YYMMDD`), and date of expiry (`YYMMDD`).
///
/// The derived password seed `SHA-1(docNo || cd || dob || cd || exp || cd)`
/// is held in a `ZeroizingDigitStore` and overwritten when released. The type
/// is deliberately not `Codable`, not `CustomStringConvertible`, and exposes
/// an empty mirror so MRZ fields never enter logs or diagnostics.
public struct MrzAccessKey: CustomReflectable, Sendable {
  /// Owned, zeroizing storage holding the 20-byte `SHA-1(MRZ_info)` seed.
  private let store: ZeroizingDigitStore

  /// Empty mirror so MRZ key material is never printed by `dump` or debuggers.
  public var customMirror: Mirror {
    Mirror(self, children: EmptyCollection())
  }

  /// Validates and derives a `PACE(MRZ)` key from the document number,
  /// six-digit date of birth (`YYMMDD`), and six-digit date of expiry
  /// (`YYMMDD`).
  ///
  /// - `documentNumber` accepts 1...9 ASCII letters, digits, or `<` fillers
  ///   (case-insensitive) and is padded on the right with `<` to 9 bytes per
  ///   ICAO Doc 9303 Part 11 section 9.7.3.
  /// - `dateOfBirth` and `dateOfExpiry` must be exactly 6 ASCII digits
  ///   (`YYMMDD`).
  public init?(
    documentNumber: String,
    dateOfBirth: String,
    dateOfExpiry: String
  ) {
    guard
      let normalizedDoc = Self.normalizeDocumentNumber(documentNumber),
      let birthData = Self.validateSixDigits(dateOfBirth),
      let expiryData = Self.validateSixDigits(dateOfExpiry)
    else {
      return nil
    }
    let fields = [normalizedDoc, birthData, expiryData]
    var mrzInfo = Data(capacity: fields.reduce(0) { $0 + $1.count + 1 })
    defer { mrzInfo.resetBytes(in: mrzInfo.indices) }
    for field in fields {
      guard let digit = Self.checkDigitByte(for: field) else { return nil }
      mrzInfo.append(field)
      mrzInfo.append(digit)
    }
    let digest = Array(Insecure.SHA1.hash(data: mrzInfo))
    self.store = ZeroizingDigitStore(bytes: digest)
  }

  /// Compute the ASCII check digit only for a valid ICAO 9303-3 field.
  internal static func checkDigitByte(for data: Data) -> UInt8? {
    var weight = TravelDocumentValues.CheckWeight.first
    var remainder = 0
    for byte in data {
      guard let value = characterValue(byte) else { return nil }
      remainder = (remainder + value * weight.rawValue) % TravelDocumentValues.mrzCheckModulus
      weight = weight.next
    }
    return TravelDocumentValues.asciiDigitZero + UInt8(remainder)
  }

  /// Computes the ICAO Doc 9303 Part 3 character value (`0...35`) or nil for
  /// characters outside `0-9`, `A-Z`, and `<`.
  internal static func characterValue(_ byte: UInt8) -> Int? {
    if byte == TravelDocumentValues.mrzFillerByte {
      return 0
    }
    if byte >= TravelDocumentValues.asciiDigitZero, byte <= TravelDocumentValues.asciiDigitNine {
      return Int(byte - TravelDocumentValues.asciiDigitZero)
    }
    if byte >= TravelDocumentValues.asciiUpperA, byte <= TravelDocumentValues.asciiUpperZ {
      return Int(byte - TravelDocumentValues.asciiUpperA) + TravelDocumentValues.mrzLetterOffset
    }
    return nil
  }

  private static func normalizeDocumentNumber(_ raw: String) -> Data? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let rawData = Data(trimmed.utf8)
    guard !rawData.isEmpty, rawData.count <= TravelDocumentValues.mrzDocumentNumberLength else {
      return nil
    }
    var normalized = Data(capacity: TravelDocumentValues.mrzDocumentNumberLength)
    for byte in rawData {
      let upper = Self.asciiUppercased(byte)
      guard Self.characterValue(upper) != nil else { return nil }
      normalized.append(upper)
    }
    while normalized.count < TravelDocumentValues.mrzDocumentNumberLength {
      normalized.append(TravelDocumentValues.mrzFillerByte)
    }
    return normalized
  }

  private static func validateSixDigits(_ raw: String) -> Data? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let data = Data(trimmed.utf8)
    guard data.count == TravelDocumentValues.mrzDateLength else { return nil }
    guard
      data.allSatisfy({ byte in
        byte >= TravelDocumentValues.asciiDigitZero && byte <= TravelDocumentValues.asciiDigitNine
      })
    else {
      return nil
    }
    return data
  }

  private static func asciiUppercased(_ byte: UInt8) -> UInt8 {
    if byte >= TravelDocumentValues.asciiLowerA, byte <= TravelDocumentValues.asciiLowerZ {
      return byte - TravelDocumentValues.asciiCaseDelta
    }
    return byte
  }

  /// Derives `K_pi = SHA-256(SHA-1(MRZ_info) || 00000003)` for AES-256 PACE.
  internal func derivedPasswordKeyStore() -> ZeroizingDigitStore {
    PaceKeyDerivation.derivedKeyStore(from: store, for: .password)
  }
}
