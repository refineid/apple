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

  /// Byte 3: OS version (`05h` = MultiApp v5 Thales, `04h` = v4.2 Gemalto).
  public let osVersion: UInt8

  /// Byte 4: program version.
  public let programVersion: UInt8

  /// Byte 5: chip identifier (varies by chip revision).
  public let chipIdentifier: UInt8

  /// Wire order from FINEID S4-1 section 3.3.1.
  internal var octets: [UInt8] {
    [familyName, productName, osVersion, programVersion, chipIdentifier]
  }

  /// Only the FINEID family and product use the MultiApp generation table.
  internal var generation: FineidCardTypeValues.Generation? {
    guard familyName == FineidCardTypeValues.preIssuingFamilyMarker,
      productName == FineidCardTypeValues.preIssuingProductMarker
    else { return nil }
    return FineidCardTypeValues.Generation(rawValue: osVersion)
  }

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

  /// Parse the five fields in order, rejecting objects with different widths.
  internal init?(fields: ArraySlice<UInt8>) {
    var iterator = fields.makeIterator()
    guard let family = iterator.next(), let product = iterator.next(),
      let version = iterator.next(), let program = iterator.next(),
      let chip = iterator.next(), iterator.next() == nil
    else { return nil }
    self.init(
      familyName: family, productName: product, osVersion: version,
      programVersion: program, chipIdentifier: chip)
  }

  /// FINEID pre-issuing fields, if present in a well-formed history.
  public static func from(answerToReset: AnswerToReset) -> Self? {
    FineidCardHistory(answerToReset)?.identity
  }

  /// The card service data byte in the same COMPACT-TLV history.
  public static func cardServiceData(from answerToReset: AnswerToReset) -> UInt8? {
    FineidCardHistory(answerToReset)?.services
  }
}
