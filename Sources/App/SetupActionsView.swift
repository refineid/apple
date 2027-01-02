// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// The same three commands stay in place as the selected document changes.
  private struct SetupActionsView<Center: View, Tools: View>: View {
    private typealias Layout = CardCredentialsView.SetupScreenLayout

    @State private var panel = CardCredentialsView.HomePanel.identity

    let mode: CardCredentialsView.ScreenMode
    let documentOpen: Bool
    let fullWidth: Bool
    let cardAction: CardCredentialsView.CardAction
    let openCard: () -> Void
    let canSign: Bool
    let homeVisible: Bool
    let choose: (CardCredentialsView.DocumentAction) -> Void
    let center: Center
    @ViewBuilder let tools: (Binding<CardCredentialsView.HomePanel>) -> Tools

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private var cardSelected: Bool { panel == .card && cardAction == .menu }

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
        .homeActionBar {
          GlassEffectContainer { actionBar }
            .frame(maxWidth: Layout.maximumWidth)
            .padding(.horizontal)
            .frame(width: controlsWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
      .onChange(of: documentOpen) { panel = .identity }
      .onChange(of: mode) { panel = .identity }
      .onChange(of: cardAction) { panel = .identity }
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

      Button {
        if cardAction == .menu {
          panel = cardSelected ? .identity : .card
        } else {
          openCard()
        }
      } label: {
        Label {
          Text("Card")
        } icon: {
          Image(systemName: cardSelected ? "person.text.rectangle.fill" : "person.text.rectangle")
            .symbolEffect(
              .breathe, isActive: homeVisible && cardAction.invitesSetup && !reduceMotion)
        }
      }
      .foregroundStyle(cardSelected ? Color.accentColor : Color.primary)
      .disabled(cardAction == .unavailable)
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
    internal enum CardAction {
      case unavailable
      case setup
      case activation
      case menu

      internal var invitesSetup: Bool { self == .setup || self == .activation }
    }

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

    private var cardAction: CardAction {
      if let displayedDocument {
        return displayedDocument.canClose || displayedPhoneID != nil ? .menu : .unavailable
      }
      if activationPending { return .activation }
      if DocumentRegistry.shared.awaitingReaderPublication { return .unavailable }
      if hasLocalHomeIdentity || travelChoice != nil || displayedPhoneID != nil { return .menu }
      if mode == .setup, isDemonstration || !readerPresence.isReaderCardPresent {
        return .setup
      }
      return .unavailable
    }

    internal var setupActionsScreen: some View {
      let identity = homeTravelIdentity
      return homeScreen(fullWidth: identity != nil) {
        if let identity {
          VStack {
            if showsSafariExtensionNotice { safariExtensionSection }
            TravelIdentityView(identity: identity)
              .id(identity.homeID)
          }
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
        cardAction: cardAction,
        openCard: openHomeCard,
        canSign: canSignFromHome,
        homeVisible: presentedRoute == nil && flowState.destination == nil
          && !demoMode.isEditorPresented,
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

  extension View {
    /// An inactive scene hides the identity, leaving an empty stack under the NFC sheet.
    internal func homeActionBar(@ViewBuilder actions: () -> some View) -> some View {
      frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .safeAreaBar(edge: .bottom, content: actions)
    }
  }
#endif
