// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

extension PinStatus.Severity {
  internal var color: Color {
    switch self {
    case .pristine:
      .green

    case .warning:
      .yellow

    case .critical:
      .red
    }
  }

  internal var badge: String {
    switch self {
    case .pristine:
      "checkmark.circle.fill"

    case .warning:
      "exclamationmark.triangle.fill"

    case .critical:
      "xmark.octagon.fill"
    }
  }

  internal var accessibilityValue: String {
    switch self {
    case .pristine:
      String(localized: "All credential attempts are available")

    case .warning:
      String(localized: "A credential has fewer than five attempts remaining")

    case .critical:
      String(localized: "A credential is blocked or has only one attempt remaining")
    }
  }
}
