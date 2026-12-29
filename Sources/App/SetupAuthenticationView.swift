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
      static let canButtonSize = 44.0
      static let canButtonOuterPadding = -10.0
      static let cardCornerRadius: CGFloat = 10
      static let contentSpacing: CGFloat = 16
      static let disabledActionOpacity = 0.3
      static let horizontalInsetCount: CGFloat = 2
      static let horizontalPadding: CGFloat = 16
      static let totalHorizontalPadding: CGFloat = horizontalPadding * horizontalInsetCount
      static let minimumScale = 0.6
      static let rowHorizontalPadding: CGFloat = 16
      static let rowVerticalPadding: CGFloat = 12
    }

    /// A change of family destroys the draft, scanner and pending submission together.
    private struct CredentialEntry: View {
      let identifier: String
      let kind: ContactlessCardKind
      let isBusy: Bool
      let onStart: (CardPriming.SetupEntry) -> Void

      private var organizationMode: Bool { kind == .organization }

      private var canStart: Bool {
        !isBusy && SetupAuthenticationFlow.canSubmit(digitCount: entry.utf8.count, kind: kind)
      }

      @State private var entry = ""
      @State private var isScanning = false
      @State private var scannerTorchEnabled = false
      @FocusState private var isEntryFocused: Bool

      /// What the field takes: a PIN 1 in organization mode, the printed
      /// digits otherwise.
      private var fieldName: String {
        if organizationMode {
          CredentialLabels.name(for: .pin1)
        } else {
          String(localized: "Card Access Number (CAN)")
        }
      }

      var body: some View {
        VStack(spacing: Layout.contentSpacing) {
          entryCard
          if organizationMode { startButton }
        }
        .onAppear {
          isEntryFocused = true
        }
        .onValueChange(of: entry) { typed in
          entry =
            organizationMode
            ? LimitedDigits.pin(typed)
            : LimitedDigits.travelAccessNumber(typed)
          if let submitted = SetupAuthenticationFlow.automaticEntry(digits: entry, kind: kind) {
            start(submitted)
          }
        }
        .sheet(isPresented: $isScanning) {
          ScannerSheet(
            torchEnabled: $scannerTorchEnabled,
            isScanning: $isScanning
          ) { digits in
            entry = LimitedDigits.travelAccessNumber(digits)
          }
        }
      }

      private var entryCard: some View {
        entryRow
          .padding(.horizontal, Layout.rowHorizontalPadding)
          .padding(.vertical, Layout.rowVerticalPadding)
          .background(
            Color(.systemBackground),
            in: RoundedRectangle(cornerRadius: Layout.cardCornerRadius)
          )
      }

      private var entryRow: some View {
        HStack {
          PersonRowLabel.cardIcon(
            systemName: "person.text.rectangle",
            lit: canStart
          )
          CredentialSecretField(
            name: fieldName,
            text: $entry,
            revealIdentifier: "cardAccessNumberReveal",
            fieldIdentifier: identifier
          ) {
            SecureField(fieldName, text: $entry, prompt: Text(verbatim: fieldName))
              .font(.body)
              .keyboardType(.numberPad)
              .textContentType(.none)
              .focused($isEntryFocused)
              .accessibilityLabel(Text(verbatim: fieldName))
              .accessibilityIdentifier(identifier)
          } validation: {
            EmptyView()
          }
          .lineLimit(1)
          .minimumScaleFactor(Layout.minimumScale)
          if !organizationMode {
            canScanButton
          }
        }
        .buttonStyle(.borderless)
      }

      private var startButton: some View {
        Button {
          guard let submitted = CardPriming.SetupEntry(digits: entry, kind: kind) else { return }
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

      @ViewBuilder private var canScanButton: some View {
        if !DemoMode.shared.isActive, CardAccessNumberScanner.isAvailable {
          Button {
            scannerTorchEnabled = false
            isScanning = true
          } label: {
            Label("Scan", systemImage: "camera")
              .labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless)
          .frame(width: Layout.canButtonSize, height: Layout.canButtonSize)
          .contentShape(Rectangle())
          .padding(Layout.canButtonOuterPadding)
        }
      }

      private func start(_ submitted: CardPriming.SetupEntry) {
        entry = ""
        guard !isBusy else { return }
        onStart(submitted)
      }
    }

    @Environment(\.dismiss)
    private var dismiss
    @EnvironmentObject private var cardSelection: OrganizationCardStore.Selection

    internal let isBusy: Bool
    internal let onStart: (CardPriming.SetupEntry) -> Void

    internal var body: some View {
      GeometryReader { geometry in
        let cardWidth = max(0, geometry.size.width - Layout.totalHorizontalPadding)
        ScrollView(.vertical) {
          VStack(spacing: Layout.contentSpacing) {
            if cardSelection.kind == .organization {
              OrganizationCardIllustration()
                .frame(width: cardWidth)
            } else {
              CardAccessNumberGuidanceView(containerWidth: cardWidth)
            }
            CredentialEntry(
              identifier: "cardAccessNumberField", kind: cardSelection.kind, isBusy: isBusy
            ) { submitted in
              guard submitted.matches(OrganizationCardStore.kind()) else { return }
              dismiss()
              onStart(submitted)
            }
            Spacer(minLength: 0)
          }
          .padding(.top, Layout.contentSpacing)
          .frame(minHeight: geometry.size.height)
          .padding(.horizontal, Layout.horizontalPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
      .navigationTitle(String(localized: "Log in to website"))
      .navigationBarTitleDisplayMode(.inline)
      .id(cardSelection.kind)
      .onAppear { cardSelection.refresh() }
    }

    /// Travel entry always accepts a CAN, including when login uses an organization PIN.
    internal static func travelEntry(
      identifier: String, onComplete: @escaping (CardAccessNumber) -> Void
    ) -> some View {
      CredentialEntry(identifier: identifier, kind: .personal, isBusy: false) { submitted in
        if let number = submitted.personalAccessNumber() { onComplete(number) }
      }
    }
  }
#endif
