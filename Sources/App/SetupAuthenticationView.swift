// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD

  import CardCore
  import SwiftUI

  /// The setup authentication prompt: the entry, then the hold.
  ///
  /// A personal card's six digits start the hold on their own, typed or
  /// scanned, with the entry field accompanied by card specimen guidance.
  /// An organization card's PIN 1 runs four to twelve digits and keeps its
  /// start button; only its longest length starts by itself. The prompt
  /// dismisses as the hold starts, leaving the hold instruction behind
  /// the system sheet.
  internal struct SetupAuthenticationView: View {
    private enum Layout {
      static let buttonHeight: CGFloat = 50
      static let contentSpacing: CGFloat = 16
      static let disabledActionOpacity = 0.3
      static let horizontalInsetCount: CGFloat = 2
      static let horizontalPadding: CGFloat = 16
      static let totalHorizontalPadding: CGFloat = horizontalPadding * horizontalInsetCount
    }

    private struct OrganizationEntry: View {
      let isBusy: Bool
      let onStart: (CardPriming.SetupEntry) -> Void
      @State private var entry = ""

      private var canStart: Bool {
        !isBusy
          && SetupAuthenticationFlow.canSubmit(digitCount: entry.utf8.count, kind: .organization)
      }

      var body: some View {
        VStack(spacing: Layout.contentSpacing) {
          CardCredentialRow(
            identifier: "cardAccessNumberField", kind: .organization,
            canStart: canStart, entry: $entry)
          startButton
        }
        .onValueChange(of: entry) { typed in
          entry = LimitedDigits.pin(typed)
          if let submitted = SetupAuthenticationFlow.automaticEntry(
            digits: entry, kind: .organization)
          {
            start(submitted)
          }
        }
      }

      private var startButton: some View {
        Button {
          guard let submitted = CardPriming.SetupEntry(digits: entry, kind: .organization) else {
            return
          }
          start(submitted)
        } label: {
          Label(
            String(localized: "Read Organization Card"),
            systemImage: "person.badge.key.fill"
          )
          .font(.body.weight(.semibold))
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity)
          .frame(height: Layout.buttonHeight)
          .background(
            canStart
              ? Color.accentColor : Color.secondary.opacity(Layout.disabledActionOpacity),
            in: Capsule()
          )
          .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .disabled(!canStart)
        .accessibilityIdentifier("primeStartButton")
      }

      private func start(_ submitted: CardPriming.SetupEntry) {
        entry = ""
        guard !isBusy else { return }
        onStart(submitted)
      }
    }

    @EnvironmentObject private var cardSelection: OrganizationCardStore.Selection

    internal let isBusy: Bool
    internal let correcting: Bool
    internal let onStart: (CardPriming.SetupEntry) -> Void

    internal var body: some View {
      GeometryReader { geometry in
        let cardWidth = max(0, geometry.size.width - Layout.totalHorizontalPadding)
        ScrollView(.vertical) {
          VStack(spacing: Layout.contentSpacing) {
            if cardSelection.kind == .organization {
              OrganizationCardIllustration()
                .frame(width: cardWidth)
              OrganizationEntry(isBusy: isBusy, onStart: start)
            } else {
              CardAccessNumberGuidanceView(containerWidth: cardWidth)
              CardAccessEntry(
                identifier: "cardAccessNumberField",
                correction: correcting ? TravelDocumentModel.Failure.incorrectCAN.text : nil
              ) { number in
                start(CardPriming.SetupEntry(access: number))
              }
            }
            Spacer(minLength: 0)
          }
          .padding(.top, Layout.contentSpacing)
          .frame(minHeight: geometry.size.height)
          .padding(.horizontal, Layout.horizontalPadding)
        }
        .defaultScrollAnchor(correcting ? .bottom : .top, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollBounceBehavior(.basedOnSize)
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
      .navigationTitle("Card")
      .navigationBarTitleDisplayMode(.inline)
      .id(cardSelection.kind)
      .onAppear { cardSelection.refresh() }
    }

    private func start(_ submitted: CardPriming.SetupEntry) {
      guard !isBusy, submitted.matches(OrganizationCardStore.kind()) else { return }
      onStart(submitted)
    }
  }
#endif
