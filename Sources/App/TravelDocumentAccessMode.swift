// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Access credential type used to open an ICAO Doc 9303 travel document chip.
internal enum TravelDocumentAccessMode: String, CaseIterable, Equatable, Sendable {
  /// Six-digit Card Access Number printed on FINEID cards and modern passports (`PACE(CAN)`).
  case can = "can"

  /// Document number, date of birth, and date of expiry (`PACE(MRZ)`).
  case mrz = "mrz"

  /// Short localized label for the segmented access-mode control.
  internal var label: String {
    switch self {
    case .can:
      String(localized: "CAN")

    case .mrz:
      String(localized: "MRZ")
    }
  }
}
