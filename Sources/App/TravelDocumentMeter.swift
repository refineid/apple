// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

internal struct TravelDocumentMeter: View {
  internal let percentage: Int?

  internal var body: some View {
    HStack {
      ProgressView()
        .controlSize(.small)
      Text("Reading travel document…")
        .foregroundStyle(.secondary)
      if let percentage {
        Text(verbatim: "\(percentage) %")
          .monospacedDigit()
      }
    }
  }
}
