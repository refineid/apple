// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import SwiftUI

  /// The actions a fresh install offers, before any card is set up.
  ///
  /// Only a device with near-field access can sign or authenticate
  /// from setup. A requester first pairs with a phone.
  ///
  /// A plain stack, never form rows: several links in one list row
  /// share the row's tap target and misroute taps, and the row draws
  /// disclosure chevrons the buttons do not want.
  internal struct SetupActionsView: View {
    private enum Layout {
      static let stackSpacing: CGFloat = 12
    }

    internal let offersNearField: Bool
    internal let choose: (CardCredentialsView.DocumentAction) -> Void

    internal var body: some View {
      VStack(spacing: Layout.stackSpacing) {
        if offersNearField {
          signButton
        }
        #if FEATURE_DOCUMENT_VERIFICATION
          verifyButton
        #endif
        if offersNearField {
          authenticateButton
          travelDocumentButton
        }
      }
    }

    #if FEATURE_DOCUMENT_VERIFICATION
      private var verifyButton: some View {
        Button {
          choose(.verify)
        } label: {
          SetupActionLabel(
            title: String(localized: "Verify document"),
            systemImage: CardCredentialsView.verificationSymbolName
          )
        }
        .accessibilityIdentifier("verifyDocuments")
      }
    #endif

    private var signButton: some View {
      Button {
        choose(.sign)
      } label: {
        SetupActionLabel(
          title: String(localized: "Sign document"),
          systemImage: "signature"
        )
      }
      .accessibilityIdentifier("signDocuments")
    }

    private var authenticateButton: some View {
      NavigationLink(value: CardCredentialsView.Route.authenticate) {
        SetupActionLabel(
          title: String(localized: "Log in to website"),
          systemImage: "person.badge.key.fill"
        )
      }
      .accessibilityIdentifier("setupAuthenticate")
    }

    private var travelDocumentButton: some View {
      NavigationLink(value: CardCredentialsView.Route.travelDocument) {
        SetupActionLabel(
          title: String(localized: "Travel Document"),
          systemImage: "person.text.rectangle"
        )
      }
      .accessibilityIdentifier("setupTravelDocument")
    }
  }
#endif
