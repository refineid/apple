// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

extension CardCredentialsView {
  #if os(iOS)
    private enum Removal: Equatable {
      case demonstration(UUID)
      case registration(Data)
      case phone(Data)
    }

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
      .disabled(!canServeCard)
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
      .disabled(!managementAvailable)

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
        TextField(
          "Card Access Number (CAN)",
          text: $cardAccessNumberEntry
        )
        .font(.body)
        .autocorrectionDisabled()
        .writingToolsBehavior(.disabled)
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
    private var removal: Removal? {
      if let pairID = displayedPhoneID { return .phone(pairID) }
      guard displayedDocument == nil, case .identity = mode else { return nil }
      if isDemonstration { return .demonstration(demoMode.sourceID) }
      #if REFINEID_LOCAL_CARD
        guard !readerPresence.isReaderCardPresent,
          let certificate = PhoneCardPrime.current?.authenticationCertificate
        else { return nil }
        return .registration(certificate)
      #else
        return nil
      #endif
    }

    /// Recheck the selection in the task that performs the removal.
    private func remove(_ target: Removal) async {
      guard removal == target else { return }
      switch target {
      case .phone(let pairID):
        pairingModel.cancel()
        await pairingModel.forget(pairID: pairID)
      case .demonstration, .registration:
        await forgetCurrentIdentity()
      }
    }

    internal func cardActions(panel: Binding<HomePanel>) -> some View {
      GlassEffectContainer {
        VStack(spacing: Self.sectionSpacing) {
          if hasLocalHomeIdentity, displayedDocument == nil { localActions }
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
          if let removal {
            Button(role: .destructive) {
              panel.wrappedValue = .identity
              Task { await remove(removal) }
            } label: {
              Label("Remove identity", systemImage: "trash")
            }
            .accessibilityIdentifier("forgetCardIdentityButton")
          }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .labelStyle(.titleAndIcon)
      }
      .onChange(of: removal) { panel.wrappedValue = .identity }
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
