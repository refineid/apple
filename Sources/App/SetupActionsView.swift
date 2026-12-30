// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import SwiftUI

  /// These buttons start tasks, so the group has no selected item.
  private struct SetupActionsView: View {
    private static let minimumStackRadius: CGFloat = 24

    let canStartCardRead: Bool
    let choose: (CardCredentialsView.DocumentAction) -> Void

    @ViewBuilder var body: some View {
      if canStartCardRead || UIDevice.current.userInterfaceIdiom == .phone {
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
          .glassEffect(in: .rect(corners: .concentric(minimum: .fixed(Self.minimumStackRadius))))
        }
        .buttonStyle(.plain)
      } else {
        #if FEATURE_DOCUMENT_VERIFICATION
          verify
            .labelStyle(SetupActionLabel())
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
        #endif
      }
    }

    @ViewBuilder private var actions: some View {
      Button("Sign", systemImage: "signature") {
        choose(.sign)
      }
      .disabled(!canStartCardRead)
      .accessibilityLabel("Sign document")
      .accessibilityIdentifier("signDocuments")

      verify

      NavigationLink(value: CardCredentialsView.Route.authenticate) {
        Label("Log in", systemImage: "person.badge.key.fill")
      }
      .disabled(!canStartCardRead)
      .accessibilityLabel("Log in to website")
      .accessibilityIdentifier("setupAuthenticate")
    }

    @ViewBuilder private var verify: some View {
      #if FEATURE_DOCUMENT_VERIFICATION
        Button("Verify", systemImage: CardCredentialsView.verificationSymbolName) {
          choose(.verify)
        }
        .accessibilityLabel("Verify document")
        .accessibilityIdentifier("verifyDocuments")
      #endif
    }
  }

  extension CardCredentialsView {
    private enum SetupScreenLayout {
      static let contentSpacing: CGFloat = 16
      static let horizontalPadding: CGFloat = 16
      static let maximumWidth: CGFloat = 460
    }

    internal var setupActionsScreen: some View {
      homeScreen {
        ScrollView {
          VStack(spacing: SetupScreenLayout.contentSpacing) {
            if !isDemonstration, readerPresence.isReaderConnected {
              if !readerPresence.isReaderCardPresent {
                Text("Insert the card into the reader.")
                  .accessibilityIdentifier("insertReaderCard")
              }
            } else if mode == .remoteOnly {
              remoteSetupAction
            }
            documentImportError
            setupFailureContent
          }
          .frame(maxWidth: SetupScreenLayout.maximumWidth)
          .padding(SetupScreenLayout.horizontalPadding)
          .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
      }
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

    internal func homeScreen(@ViewBuilder content: () -> some View) -> some View {
      let center = content()
      return GeometryReader { bounds in
        let controlsWidth = Self.actionRegionWidth(in: bounds)
        center
          .frame(width: displayedDocument == nil ? controlsWidth : bounds.size.width)
          .frame(maxWidth: .infinity, alignment: .leading)
          .safeAreaBar(edge: .bottom) {
            SetupActionsView(
              canStartCardRead: displayedDocument == nil && mode == .setup, choose: chooseDocument
            )
            .frame(maxWidth: SetupScreenLayout.maximumWidth)
            .padding(.horizontal)
            .frame(width: controlsWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
          }
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
  }
#endif
