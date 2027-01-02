// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// Only the CAN field offers the QR scanner.
  internal struct CardCredentialRow: View {
    private enum Layout {
      static let canButtonSize = 44.0
      static let canButtonOuterPadding = -10.0
      static let minimumScale = 0.6
      static let padding: CGFloat = 8
      static let cornerRadius: CGFloat = 24
    }

    internal let identifier: String
    internal let kind: ContactlessCardKind
    internal let canStart: Bool
    @Binding internal var entry: String
    internal var focusOnAppear = true
    @FocusState private var isEntryFocused: Bool
    #if REFINEID_LOCAL_CARD
      @State private var isScanning = false
      @State private var scannerTorchEnabled = false
    #endif

    private var fieldName: String {
      kind == .organization
        ? CredentialLabels.name(for: .pin1)
        : String(localized: "Card Access Number (CAN)")
    }

    internal var body: some View {
      HStack {
        PersonRowLabel.cardIcon(systemName: "person.text.rectangle", lit: canStart)
        entryField
        #if REFINEID_LOCAL_CARD
          if kind == .personal, !DemoMode.shared.isActive, CardAccessNumberScanner.isAvailable {
            scanButton
          }
        #endif
      }
      .buttonStyle(.borderless)
      .padding(.horizontal)
      .padding(.vertical, Layout.padding)
      .glassEffect(in: .rect(cornerRadius: Layout.cornerRadius))
      .onAppear { if focusOnAppear { isEntryFocused = true } }
    }

    @ViewBuilder private var entryField: some View {
      if kind == .organization {
        CredentialSecretField(
          name: fieldName, text: $entry,
          revealIdentifier: "cardAccessNumberReveal", fieldIdentifier: identifier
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
      } else {
        TextField(fieldName, text: $entry, prompt: Text(verbatim: fieldName))
          .font(.body)
          .keyboardType(.numberPad)
          .textContentType(.none)
          .autocorrectionDisabled()
          .writingToolsBehavior(.disabled)
          .focused($isEntryFocused)
          .accessibilityLabel(Text(verbatim: fieldName))
          .accessibilityIdentifier(identifier)
          .lineLimit(1)
          .minimumScaleFactor(Layout.minimumScale)
      }
    }

    #if REFINEID_LOCAL_CARD
      private var scanButton: some View {
        Button {
          scannerTorchEnabled = false
          isScanning = true
        } label: {
          Label("Scan", systemImage: "camera").labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .frame(width: Layout.canButtonSize, height: Layout.canButtonSize)
        .contentShape(Rectangle())
        .padding(Layout.canButtonOuterPadding)
        .sheet(isPresented: $isScanning) {
          ScannerSheet(torchEnabled: $scannerTorchEnabled, isScanning: $isScanning) { digits in
            entry = LimitedDigits.travelAccessNumber(digits)
          }
        }
      }
    #endif
  }
#endif
