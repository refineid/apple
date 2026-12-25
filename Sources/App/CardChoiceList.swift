// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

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
      let chosenDocumentID = selection.chosenCard?.documentID
      VStack(alignment: .leading, spacing: Self.rowSpacing) {
        ForEach(selection.cards, id: \.documentID) { card in
          if card.documentID != selection.cards.first?.documentID {
            Divider()
          }
          cardRow(for: card, isChosen: chosenDocumentID == card.documentID)
        }
      }
      .padding(.vertical, Self.listVerticalPadding)
      .accessibilityIdentifier("cardChoice")
    }

    private func cardRow(for card: DocumentChoice, isChosen: Bool) -> some View {
      HStack(spacing: Self.rowContentSpacing) {
        VStack(alignment: .leading, spacing: Self.labelSpacing) {
          Text(verbatim: card.holderLine)
          if let serial = card.printedSerial {
            Text(verbatim: serial)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The button keeps its footprint on the chosen line too, so no
        // line changes size when the choice moves.
        ZStack(alignment: .trailing) {
          Button("Select") { selection.choose(card.documentID) }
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
