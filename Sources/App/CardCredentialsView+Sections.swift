// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

extension CardCredentialsView {
  #if os(iOS)
    internal var safariExtensionStatus: SafariWebEidExtensionStatus {
      SafariWebEidExtensionStatus.shared
    }

    internal var isEstonianLocalCard: Bool {
      if hasReaderIdentity {
        return retryHealth.isEstonianCard
      }
      return hasIdentity && hasPrimedEstonianCard
    }

    internal var isSafariExtensionGuideEligible: Bool {
      SafariWebEidExtensionStatus.isEligible(
        isDemoMode: isDemonstration,
        hasLocalIdentity: hasLocalHomeIdentity,
        isEstonianCard: isEstonianLocalCard,
        pairedCard: mode == .remoteOnly ? remoteModel : nil
      )
    }

    internal var showsSafariExtensionNotice: Bool {
      SafariWebEidExtensionStatus.shouldShowGuide(
        isDemoMode: isDemonstration,
        hasLocalIdentity: hasLocalHomeIdentity,
        isEstonianCard: isEstonianLocalCard,
        pairedCard: mode == .remoteOnly ? remoteModel : nil,
        extensionState: safariExtensionStatus.state
      )
    }

    internal var safariExtensionSection: some View {
      Button("Enable Web eID in Safari…", systemImage: "safari") {
        safariExtensionStatus.openPreferences()
      }
      .buttonStyle(.glass)
      .accessibilityIdentifier("openSafariExtensionSettings")
    }

    private var canServeCard: Bool {
      SupportedCardTransports.servesRemoteCards || (isDemonstration && offersNearField)
    }

    @ViewBuilder private var localActions: some View {
      NavigationLink(value: Route.remoteAccess) {
        Label {
          Text("Remote Access")
        } icon: {
          Image(systemName: remoteAccessSymbolName)
            .foregroundStyle(canServeCard ? remoteAccessTint : .secondary)
        }
      }
      .disabled(!canServeCard || !hasLocalHomeIdentity || displayedDocument != nil)
      .accessibilityValue(isActivelyConnected ? Text("Connected") : Text(""))
      .accessibilityIdentifier("RappPairingRow")

      Button(action: openCardManagement) {
        Label {
          Text("Personal Identification Numbers (PINs)")
        } icon: {
          CredentialRetryHealthKey(
            level: retryHealth.level,
            systemName: "key.2.on.ring.fill",
            routeAvailable: managementAvailable,
            pin2RequiresChange: retryHealth.pin2RequiresChangeBeforeSigning)
        }
      }
      .accessibilityIdentifier("pinCodesButton")
      .disabled(!hasLocalHomeIdentity || !managementAvailable || displayedDocument != nil)

    }

    /// The Mac switch's symbol, slashed while remote use is off.
    private var remoteAccessSymbolName: String {
      remoteAccessEnabled ? RemoteUseSymbol.enabled : RemoteUseSymbol.disabled
    }

    private var remoteAccessTint: Color {
      if isActivelyConnected {
        .green
      } else if remoteAccessEnabled {
        .accentColor
      } else {
        .primary
      }
    }

    internal var readerIdentitySection: some View {
      CardReaderIdentitySection(holders: readerHolders)
    }

  #endif

  #if os(macOS)
    internal var readerIdentitySection: some View {
      EmptyView()
    }
  #endif

  @ViewBuilder internal var createIdentitySection: some View {
    #if os(iOS)
      EmptyView()
    #else
      Section {
        SecureField(
          "Card Access Number (CAN)",
          text: $cardAccessNumberEntry
        )
        .font(.body)
        // A macOS form field otherwise gives VoiceOver its title only as
        // placeholder text.
        .accessibilityLabel(Text("Card Access Number (CAN)"))
        .accessibilityIdentifier("cardAccessNumberField")
        .onValueChange(of: cardAccessNumberEntry) { typed in
          cardAccessNumberEntry = LimitedDigits.cardAccessNumber(typed)
        }
      } header: {
        CompactSectionHeader(title: String(localized: "Connect"))
      }
    #endif
  }

  #if os(iOS)
    internal func cardActions(panel: Binding<HomePanel>) -> some View {
      GlassEffectContainer {
        VStack(spacing: Self.sectionSpacing) {
          localActions
          if let travelChoice {
            TravelAction(choice: travelChoice, open: openTravelDocument)
          }
          if let displayedDocument, displayedDocument.canClose {
            Button(role: .close) {
              panel.wrappedValue = .identity
              displayedDocument.close(displayedDocument.source)
            }
            .accessibilityIdentifier("closeHomeDocument")
          }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .labelStyle(.titleAndIcon)
      }
      .onAppear {
        syncRemoteAccessToggle()
        pairingModel.refresh()
      }
      .onReceive(pairingModel.$phase) { _ in
        syncRemoteAccessToggle()
      }
      .onReceive(
        NotificationCenter.default.publisher(
          for: RappPairingModel.pairingsDidChangeNotification)
      ) { _ in
        pairingModel.refresh()
        syncRemoteAccessToggle()
      }
    }

  #endif
}
