// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// One local CAN field for setup, attached readers and travel requests.
  internal struct CardAccessEntry: View {
    internal let identifier: String
    internal var focusOnAppear = true
    internal var correction: String?
    internal let onComplete: (CardAccessNumber) -> Void
    @State private var entry = ""

    internal var body: some View {
      VStack {
        CardCredentialRow(
          identifier: identifier, kind: .personal,
          canStart: entry.utf8.count == CardAccessNumber.digitCount, entry: $entry,
          focusOnAppear: focusOnAppear || correction != nil
        )
        .id(correction)
        .onValueChange(of: entry) { typed in
          guard let number = Self.completed(typed) else {
            entry = LimitedDigits.travelAccessNumber(typed)
            return
          }
          entry = ""
          onComplete(number)
        }
        if let message = correction, entry.isEmpty {
          Text(verbatim: message)
            .font(.footnote)
            .foregroundStyle(.red)
            .accessibilityIdentifier("travelDocumentFailure")
            .onAppear { AccessibilityNotification.Announcement(message).post() }
        }
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      .privacySensitive()
    }

    internal static func completed(_ typed: String) -> CardAccessNumber? {
      CardAccessNumber(digits: LimitedDigits.travelAccessNumber(typed))
    }
  }
#endif
