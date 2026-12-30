// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// NFC setup leaves the home bar while a local reader owns the card.
  private struct SetupActionsView<Center: View, Tools: View>: View {
    private typealias Layout = CardCredentialsView.SetupScreenLayout

    @State private var panel = CardCredentialsView.HomePanel.identity

    let mode: CardCredentialsView.ScreenMode
    let documentOpen: Bool
    let fullWidth: Bool
    let readerOccupied: Bool
    let canSign: Bool
    let canManage: Bool
    let choose: (CardCredentialsView.DocumentAction) -> Void
    let center: Center
    @ViewBuilder let tools: (Binding<CardCredentialsView.HomePanel>) -> Tools

    private var cardSelected: Bool { panel == .card && canManage }

    var body: some View {
      GeometryReader { bounds in
        let controlsWidth = Self.actionRegionWidth(in: bounds)
        ZStack {
          // A menu does not end a live read or destroy the verified result.
          center
            .opacity(cardSelected ? 0 : 1)
            .accessibilityHidden(cardSelected)
            .allowsHitTesting(!cardSelected)
          if cardSelected { tools($panel) }
        }
        .frame(width: fullWidth && !cardSelected ? bounds.size.width : controlsWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .safeAreaBar(edge: .bottom) {
          actionBar
            .frame(maxWidth: Layout.maximumWidth)
            .padding(.horizontal)
            .frame(width: controlsWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
      .onChange(of: documentOpen) { panel = .identity }
      .onChange(of: mode) { panel = .identity }
      .onChange(of: canManage) { panel = .identity }
    }

    private var actionBar: some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 0) {
          actions
        }
        .labelStyle(SetupActionLabel(fillsColumn: true))
        .padding(.horizontal)
        .glassEffect()

        VStack(alignment: .leading) {
          actions
        }
        .font(.caption.weight(.medium))
        .labelStyle(.titleAndIcon)
        .padding()
        .glassEffect(in: .rect(corners: .concentric(minimum: .fixed(Layout.minimumStackRadius))))
      }
      .buttonStyle(.plain)
    }

    @ViewBuilder private var actions: some View {
      Button("Sign", systemImage: "signature") {
        choose(.sign)
      }
      .disabled(!canSign)
      .accessibilityLabel("Sign document")
      .accessibilityIdentifier("signDocuments")

      #if FEATURE_DOCUMENT_VERIFICATION
        Button("Verify", systemImage: CardCredentialsView.verificationSymbolName) {
          choose(.verify)
        }
        .accessibilityLabel("Verify document")
        .accessibilityIdentifier("verifyDocuments")
      #endif

      if !readerOccupied {
        NavigationLink(value: CardCredentialsView.Route.authenticate) {
          Label("Log in", systemImage: "person.badge.key.fill")
        }
        .disabled(documentOpen || mode != .setup)
        .accessibilityLabel("Log in to website")
        .accessibilityIdentifier("setupAuthenticate")
      }

      Button(
        "Card", systemImage: cardSelected ? "person.text.rectangle.fill" : "person.text.rectangle"
      ) {
        panel = panel == .identity ? .card : .identity
      }
      .foregroundStyle(cardSelected ? Color.accentColor : Color.primary)
      .disabled(!canManage)
      .accessibilityAddTraits(cardSelected ? .isSelected : [])
      .accessibilityIdentifier("cardActions")
    }

    /// Keep pairing and the buttons together on one side of a vertical fold.
    private static func actionRegionWidth(in bounds: GeometryProxy) -> CGFloat {
      if #available(iOS 27.1, *),
        let fold = bounds.reservedRegions(kind: .division).first(where: {
          region in region.frame.height > region.frame.width
        })
      {
        return max(0, fold.frame.minX - fold.margins.leading)
      }
      return bounds.size.width
    }
  }

  extension CardCredentialsView {
    internal enum HomePanel {
      case card
      case identity
    }

    fileprivate enum SetupScreenLayout {
      static let minimumStackRadius: CGFloat = 24
      static let contentSpacing: CGFloat = 16
      static let horizontalPadding: CGFloat = 16
      static let maximumWidth: CGFloat = 460
    }

    internal var setupActionsScreen: some View {
      let identity = homeTravelIdentity
      let remove: (() -> Void)? = hasReaderIdentity ? nil : { forgetCurrentIdentity() }
      return homeScreen(fullWidth: identity != nil) {
        if let identity {
          TravelIdentityView(
            identity: identity, onRemove: remove
          )
          .id(identity.homeID)
        } else {
          setupContent
        }
      }
    }

    private var setupContent: some View {
      centeredContent {
        if showsSafariExtensionNotice {
          safariExtensionSection
        }
        if !isDemonstration, readerPresence.isReaderConnected,
          mode == .setup || (mode == .remoteOnly && remoteModel.holder == nil)
        {
          if !readerPresence.isReaderCardPresent {
            Text("Insert the card into the reader.")
              .accessibilityIdentifier("insertReaderCard")
          }
        } else {
          identityArea
        }
        if mode != .setup, signingBlockedByInitialPin2 {
          Text("Change PIN 2 so you can sign documents.")
            .foregroundStyle(.orange)
            .accessibilityIdentifier("pin2ChangeRequiredNotice")
        }
        setupFailureContent
      }
    }

    private func centeredContent(@ViewBuilder _ content: () -> some View) -> some View {
      ScrollView {
        VStack(spacing: SetupScreenLayout.contentSpacing, content: content)
          .frame(maxWidth: SetupScreenLayout.maximumWidth)
          .padding(SetupScreenLayout.horizontalPadding)
          .frame(maxWidth: .infinity)
      }
      .defaultScrollAnchor(.center, for: .alignment)
      .scrollDismissesKeyboard(.interactively)
    }

    internal func homeScreen(fullWidth: Bool, @ViewBuilder content: () -> some View)
      -> some View
    {
      let documentOpen = displayedDocument != nil
      return SetupActionsView(
        mode: mode,
        documentOpen: documentOpen,
        fullWidth: documentOpen || fullWidth,
        readerOccupied: hasReaderIdentity
          || (!isDemonstration && readerPresence.isReaderCardPresent),
        canSign: !documentOpen
          && (mode == .setup || (signingAvailable && !signingBlockedByInitialPin2)),
        canManage: documentOpen || hasLocalHomeIdentity || travelChoice != nil,
        choose: chooseDocument,
        center: content(),
        tools: { panel in
          centeredContent {
            cardActions(panel: panel)
            setupFailureContent
          }
        }
      )
    }
  }
#endif
