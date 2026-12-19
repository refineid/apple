// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// One LDS data group number, `DataGroupNumber ::= INTEGER (1..16)`
/// (ICAO Doc 9303 Part 10 section 4.6.2).
///
/// A value outside the range cannot be represented, so an inventory built
/// from these never names a file the standard does not define.
public enum DataGroupNumber: Int, CaseIterable, Comparable, Sendable {
  /// DG1: machine readable zone.
  case dg1 = 1
  /// DG10: substance features.
  case dg10 = 10
  /// DG11: additional personal details.
  case dg11 = 11
  /// DG12: additional document details.
  case dg12 = 12
  /// DG13: optional details.
  case dg13 = 13
  /// DG14: security options.
  case dg14 = 14
  /// DG15: Active Authentication public key.
  case dg15 = 15
  /// DG16: persons to notify.
  case dg16 = 16
  /// DG2: encoded face.
  case dg2 = 2
  /// DG3: encoded fingers.
  case dg3 = 3
  /// DG4: encoded eyes.
  case dg4 = 4
  /// DG5: displayed portrait.
  case dg5 = 5
  /// DG6: reserved.
  case dg6 = 6
  /// DG7: displayed signature or usual mark.
  case dg7 = 7
  /// DG8: data features.
  case dg8 = 8
  /// DG9: structure features.
  case dg9 = 9

  /// Orders data groups numerically from DG1 through DG16.
  public static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}
