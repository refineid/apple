// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import SwiftUI

  /// The identity lines of two or more cards, stacked vertically inside the
  /// identity box, each with its printed card number and a Select button.
  ///
  /// None is chosen until the holder clicks one: the card a PIN is spent on
  /// is the holder's choice, never a default. The chosen line shows a check
  /// mark in place of its button.
  internal struct CardChoiceList: View {
    private static let rowSpacing: CGFloat = 8
    private static let rowContentSpacing: CGFloat = 8
    private static let labelSpacing: CGFloat = 2
    private static let listVerticalPadding: CGFloat = 8

    internal let selection: CardSelection

    internal var body: some View {
      VStack(alignment: .leading, spacing: Self.rowSpacing) {
        ForEach(selection.cards, id: \.tokenID) { card in
          if card.tokenID != selection.cards.first?.tokenID {
            Divider()
          }
          cardRow(for: card)
        }
      }
      .padding(.vertical, Self.listVerticalPadding)
      .accessibilityIdentifier("cardChoice")
    }

    private func cardRow(for card: SelectableCard) -> some View {
      HStack(spacing: Self.rowContentSpacing) {
        VStack(alignment: .leading, spacing: Self.labelSpacing) {
          Text(verbatim: card.holderLine)
          if let serial = TokenInstanceID.printedSerial(fromTokenIdentifier: card.tokenID) {
            Text(verbatim: serial)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The button keeps its footprint on the chosen line too, so no
        // line changes size when the choice moves.
        let isChosen = selection.chosen == card.tokenID
        ZStack(alignment: .trailing) {
          Button("Select") { selection.choose(card.tokenID) }
            .accessibilityLabel(Text("Select \(card.holderLine)"))
            .opacity(isChosen ? 0 : 1)
            .disabled(isChosen)
            .accessibilityHidden(isChosen)
          if isChosen {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(.tint)
              .accessibilityLabel(Text("Selected"))
          }
        }
      }
    }
  }

#endif
