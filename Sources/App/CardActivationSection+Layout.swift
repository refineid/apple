// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

extension CardActivationSection {
  internal func sections(
    entryRow: some View,
    firstRows: some View,
    secondRows: some View,
    button: some View,
    mobileButton: some View
  ) -> some View {
    Group {
      // The button is the last group's footer on the Mac, where a row
      // of its own would draw a box around it.
      Section {
        entryRow
      } header: {
        CardActivationHeader(isOrganizationCard: model.activation == .organization)
      } footer: {
        if asksNoPin { button }
      }
      if asksPin1 {
        Section {
          firstRows
        } header: {
          Text("Basic PIN 1")
            .accessibilityAddTraits(.isHeader)
        } footer: {
          if !asksPin2 { button }
        }
      }
      if asksPin2 {
        Section {
          secondRows
        } header: {
          Text("Signature PIN 2")
            .accessibilityAddTraits(.isHeader)
        } footer: {
          button
        }
      }
      #if os(iOS)
        mobileButton
      #endif
    }
  }
}
