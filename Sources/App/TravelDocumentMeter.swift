// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

internal struct TravelDocumentMeter: View {
  internal let percentage: Int?

  internal var body: some View {
    HStack {
      Text("Reading travel document…")
        .foregroundStyle(.secondary)
      Text(verbatim: NearFieldMeter.count(percentage ?? 0))
        .monospacedDigit()
    }
  }
}
