// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// One heading for the holder, with or without verified travel images.
  internal struct TravelIdentityRow: View {
    internal let name: String
    internal let identifier: String

    internal var body: some View {
      Text(verbatim: name)
        .font(.title2)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(identifier)
        .privacySensitive()
    }
  }
#endif
