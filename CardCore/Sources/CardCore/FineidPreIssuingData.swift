// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// FINEID interpretation of the ISO/IEC 7816-4 pre-issuing data
/// (compact-TLV tag `6`, 5 bytes), per FINEID S4-1 section 3.3.1.
///
/// Mirrors `refineid_atr::FineidPreIssuingData` so ATR classification is
/// driven by typed pre-issuing fields rather than raw byte-table offsets.
public struct FineidPreIssuingData: Equatable, Hashable, Sendable {
  /// Byte 1: family name marker (`B0h` on observed FINEID MultiApp cards).
  public let familyName: UInt8

  /// Byte 2: product name marker (`85h`).
  public let productName: UInt8

  /// Byte 3: OS version (`05h` = MultiApp v5.0 Thales, `04h` = v4.2 Gemalto).
  public let osVersion: UInt8

  /// Byte 4: program version.
  public let programVersion: UInt8

  /// Byte 5: chip identifier (varies by chip revision).
  public let chipIdentifier: UInt8

  /// Creates pre-issuing data from its five validated field bytes.
  public init(
    familyName: UInt8,
    productName: UInt8,
    osVersion: UInt8,
    programVersion: UInt8,
    chipIdentifier: UInt8
  ) {
    self.familyName = familyName
    self.productName = productName
    self.osVersion = osVersion
    self.programVersion = programVersion
    self.chipIdentifier = chipIdentifier
  }

  /// Extracts FINEID pre-issuing data from COMPACT-TLV historical bytes.
  ///
  /// Looks for category indicator `80h`, tag `6`, length `5` in
  /// `answerToReset` and returns nil when absent or malformed.
  public static func from(answerToReset: AnswerToReset) -> Self? {
    let historical = answerToReset.historicalBytes
    guard historical.first == FineidCardTypeValues.compactTlvCategoryIndicator else {
      return nil
    }
    var index = 1
    while index < historical.count {
      let header = historical[index]
      let tag = header >> FineidCardTypeValues.compactTlvTagShift
      let length = Int(header & FineidCardTypeValues.compactTlvLengthMask)
      let valueStart = index + 1
      let valueEnd = valueStart + length
      guard valueEnd <= historical.count else { return nil }
      if tag == FineidCardTypeValues.compactTlvPreIssuingTag {
        guard length == FineidCardTypeValues.preIssuingLength else { return nil }
        var iterator = historical[valueStart..<valueEnd].makeIterator()
        guard
          let family = iterator.next(),
          let product = iterator.next(),
          let operatingSystem = iterator.next(),
          let program = iterator.next(),
          let chip = iterator.next()
        else {
          return nil
        }
        return Self(
          familyName: family,
          productName: product,
          osVersion: operatingSystem,
          programVersion: program,
          chipIdentifier: chip
        )
      }
      index = valueEnd
    }
    return nil
  }

  /// Extracts the ISO/IEC 7816-4 card service data byte (compact-TLV tag `3`,
  /// length `1`) from `answerToReset`, or nil when absent.
  public static func cardServiceData(from answerToReset: AnswerToReset) -> UInt8? {
    let historical = answerToReset.historicalBytes
    guard historical.first == FineidCardTypeValues.compactTlvCategoryIndicator else {
      return nil
    }
    var index = 1
    while index < historical.count {
      let header = historical[index]
      let tag = header >> FineidCardTypeValues.compactTlvTagShift
      let length = Int(header & FineidCardTypeValues.compactTlvLengthMask)
      let valueStart = index + 1
      let valueEnd = valueStart + length
      guard valueEnd <= historical.count else { return nil }
      if tag == FineidCardTypeValues.compactTlvCardServiceDataTag {
        guard length == FineidCardTypeValues.cardServiceDataLength else { return nil }
        return historical[valueStart]
      }
      index = valueEnd
    }
    return nil
  }
}
