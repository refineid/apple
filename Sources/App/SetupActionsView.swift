// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import SwiftUI

  /// These buttons start tasks, so the group has no selected item.
  private struct SetupActionsView: View {
    private struct ActionLabel: LabelStyle {
      func makeBody(configuration: Configuration) -> some View {
        VStack {
          configuration.icon.font(.title2)
          configuration.title.font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical)
        .contentShape(.rect)
      }
    }

    let choose: (CardCredentialsView.DocumentAction) -> Void

    var body: some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 0) {
          actions
        }
        .labelStyle(ActionLabel())
        .buttonStyle(.plain)
        .padding(.horizontal)
        .glassEffect()

        VStack {
          actions
        }
        .font(.caption.weight(.medium))
        .labelStyle(.titleAndIcon)
        .buttonStyle(.glass)
      }
    }

    @ViewBuilder private var actions: some View {
      Button("Sign", systemImage: "signature") {
        choose(.sign)
      }
      .accessibilityLabel("Sign document")
      .accessibilityIdentifier("signDocuments")

      #if FEATURE_DOCUMENT_VERIFICATION
        Button("Verify", systemImage: CardCredentialsView.verificationSymbolName) {
          choose(.verify)
        }
        .accessibilityLabel("Verify document")
        .accessibilityIdentifier("verifyDocuments")
      #endif

      NavigationLink(value: CardCredentialsView.Route.authenticate) {
        Label("Log in", systemImage: "person.badge.key.fill")
      }
      .accessibilityLabel("Log in to website")
      .accessibilityIdentifier("setupAuthenticate")
    }
  }

  extension CardCredentialsView {
    private enum SetupScreenLayout {
      static let contentSpacing: CGFloat = 16
      static let horizontalPadding: CGFloat = 16
      static let maximumWidth: CGFloat = 460
    }

    /// Only a device with near-field access can sign or authenticate from setup.
    internal var setupActionsScreen: some View {
      GeometryReader { bounds in
        ScrollView {
          VStack(spacing: SetupScreenLayout.contentSpacing) {
            if mode == .remoteOnly {
              remoteSetupAction
              verificationAction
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
        .safeAreaBar(edge: .bottom) {
          if mode == .setup {
            SetupActionsView(choose: chooseDocument)
              .frame(maxWidth: SetupScreenLayout.maximumWidth)
              .padding(.horizontal)
              .frame(width: Self.actionRegionWidth(in: bounds))
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    @ViewBuilder private var verificationAction: some View {
      #if FEATURE_DOCUMENT_VERIFICATION
        Button {
          chooseDocument(.verify)
        } label: {
          SetupActionLabel(
            title: String(localized: "Verify document"),
            systemImage: Self.verificationSymbolName)
        }
        .accessibilityIdentifier("verifyDocuments")
      #endif
    }

    /// Keep the group together on the leading pane while a vertical fold is active.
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
#endif
