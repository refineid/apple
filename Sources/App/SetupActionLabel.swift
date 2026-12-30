// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// Keep the verb under its symbol in both the home action bar and pairing control.
  internal struct SetupActionLabel: LabelStyle {
    internal var fillsColumn = false

    internal func makeBody(configuration: Configuration) -> some View {
      VStack {
        configuration.icon.font(.title2)
        configuration.title.font(.caption.weight(.medium))
          .multilineTextAlignment(.center)
      }
      .frame(maxWidth: fillsColumn ? .infinity : nil)
      .padding(.vertical, fillsColumn ? nil : 0)
      .contentShape(.rect)
    }
  }
#endif
