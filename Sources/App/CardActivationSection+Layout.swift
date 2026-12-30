// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Keep the activation fields and their action in one keyboard-aware column.
internal struct CardActivationPage<Connection: View>: View {
  #if os(iOS)
    private let maximumWidth: CGFloat = 460
  #endif
  @ObservedObject internal var model: CardManagementModel
  internal let onActivated: () -> Void
  @ViewBuilder internal let connection: () -> Connection

  internal var body: some View {
    #if os(iOS)
      GeometryReader { available in
        ScrollViewReader { proxy in
          ScrollView {
            VStack(spacing: CardCredentialsView.sectionSpacing) { content(proxy: proxy) }
              .frame(maxWidth: maximumWidth)
              .padding()
              .frame(maxWidth: .infinity, minHeight: available.size.height)
          }
          .scrollDismissesKeyboard(.interactively)
        }
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
    #else
      Form { content(proxy: nil) }.formStyle(.grouped)
    #endif
  }

  @ViewBuilder
  private func content(proxy: ScrollViewProxy?) -> some View {
    connection()
    // The classification determines which fields and limits apply.
    if model.offersActivation, model.activation?.scheme != nil, let lengths = model.pinLengths {
      CardActivationSection(model: model, lengths: lengths, onActivated: onActivated, scroll: proxy)
    }
    CardOutcomeSection(model: model)
  }
}

extension CardActivationSection {
  #if os(iOS)
    private static let cornerRadius: CGFloat = 24
    private static let rowHeight: CGFloat = 48
    private static let headingGap: CGFloat = 8

    private func fields(_ title: LocalizedStringKey, rows: some View) -> some View {
      VStack(alignment: .leading, spacing: Self.headingGap) {
        Text(title)
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal)
        VStack(spacing: 0) {
          Group(subviews: rows) { fields in
            ForEach(fields) { field in
              if field.id != fields.first?.id { Divider() }
              field
                .font(.subheadline)
                .frame(minHeight: Self.rowHeight)
            }
          }
        }
        .padding(.horizontal)
        .glassEffect(in: .rect(cornerRadius: Self.cornerRadius))
      }
    }
  #endif

  internal func sections(
    entryRow: some View,
    firstRows: some View,
    secondRows: some View,
    button: some View
  ) -> some View {
    #if os(iOS)
      VStack(spacing: CardCredentialsView.sectionSpacing) {
        GlassEffectContainer {
          VStack(spacing: CardCredentialsView.sectionSpacing) {
            fields("Activation PIN", rows: entryRow)
            if asksPin1 { fields("Basic PIN 1", rows: firstRows).id(Field.pin1) }
            if asksPin2 { fields("Signature PIN 2", rows: secondRows).id(Field.pin2) }
          }
        }
        button
      }
    #else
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
      }
    #endif
  }
}
