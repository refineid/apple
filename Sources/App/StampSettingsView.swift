// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_PDF_STAMP

  import SwiftUI

  /// The Stamp pane: whether signed PDFs receive a visible stamp.
  internal struct StampSettingsView: View {
    @AppStorage(StampStore.key)
    private var isStampEnabled = false

    internal var body: some View {
      Form {
        Toggle("Add a stamp to the PDF file", isOn: $isStampEnabled)
          .accessibilityIdentifier("stampEnabledToggle")
      }
      .formStyle(.grouped)
    }
  }

#endif
