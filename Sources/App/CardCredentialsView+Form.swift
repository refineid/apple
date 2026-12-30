// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

#if os(iOS)
  extension View {
    /// Explicit back avoids losing a partly entered activation to an edge swipe.
    internal func activationBack(_ action: @escaping () -> Void) -> some View {
      navigationBarBackButtonHidden(true)
        .toolbar {
          ToolbarItem(placement: .navigation) {
            Button(action: action) {
              Label("Back", systemImage: "chevron.backward")
            }
            .accessibilityIdentifier("activationBack")
          }
        }
    }
  }
#endif

extension CardCredentialsView {
  /// The screen's identity area, by mode.
  @ViewBuilder internal var identityArea: some View {
    switch mode {
    case .holding:
      EmptyView()

    case .readerIdentity:
      readerIdentitySection

    case .remoteOnly:
      remoteReaderSection

    case .identity(let holder):
      #if os(iOS)
        TravelIdentityRow(name: holder, identifier: "identityStatus")
      #else
        CardIdentitySection(holder: holder) {
          Task { await forgetCurrentIdentity() }
        }
      #endif

    case .setup:
      createIdentitySection
    }
  }

  #if os(iOS)
    /// The failures a setup hold can leave behind.
    @ViewBuilder internal var setupFailureContent: some View {
      #if REFINEID_LOCAL_CARD
        if mode != .readerIdentity, let failure = primingModel.failure {
          CredentialOutcomeText(message: failure, tone: .failure)
            .accessibilityIdentifier("primeFailureMessage")
        }
      #endif
      if let failure = model.failure {
        CredentialOutcomeText(message: failure, tone: .failure)
      }
    }
  #endif

  /// The screen and its navigation chrome.
  internal var navigationChrome: some View {
    Group {
      #if os(iOS)
        if let displayedDocument {
          homeScreen(fullWidth: true) {
            displayedDocument
          }
        } else if activationPending || DocumentRegistry.shared.awaitingReaderPublication {
          homeScreen(fullWidth: false) { Color.clear }
        } else if mode == .remoteOnly {
          remoteReaderScreen
        } else if case .holding(let kind) = mode {
          NearFieldHoldInstructionView(kind: kind)
        } else {
          setupActionsScreen
        }
      #else
        modeForm
      #endif
    }
    #if os(iOS)
      .toolbar {
        #if DEBUG
          if !isDemonstration,
            !ProcessInfo.processInfo.arguments.contains(DevErrorModel.hiddenArgument)
          {
            ToolbarItem(placement: .topBarTrailing) { DevErrorDisplay.Tools() }
          }
        #endif

      }
      .navigationDestination(item: $presentedRoute) { route in
        routeView(route)
      }
      .navigationDestination(item: flowDestination) { destination in
        destinationView(destination)
      }
      .navigationDestination(for: Route.self) { route in
        routeView(route)
      }
    #endif
  }

  #if os(macOS)
    private var modeForm: some View {
      Form {
        if activeHoldKind == nil {
          managementSection
        }
        identityArea
        if let failure = model.failure, activeHoldKind == nil {
          Section {
            CredentialOutcomeText(message: failure, tone: .failure)
          }
        }
      }
    }
  #endif

  internal var credentialsForm: some View {
    navigationChrome
      #if os(macOS)
        .safeAreaInset(edge: .bottom) {
          CardSetupFooter(isDemonstration: isDemonstration)
          .opacity(isCardAccessNumberFieldFocused ? 0 : 1)
          .allowsHitTesting(!isCardAccessNumberFieldFocused)
          .accessibilityHidden(isCardAccessNumberFieldFocused)
        }
      #endif
      .onAppear {
        model.refresh()
        refreshRegistration()
        synchronizeIdentityState()
        #if DEBUG && os(iOS)
          if ProcessInfo.processInfo.arguments.contains("--open-document-signing") {
            transition(.openDocumentSigning)
          }
        #endif
      }
      #if os(iOS)
        .onChange(of: DocumentRegistry.shared.activationTarget, initial: true) {
          previous, current in
          if current == nil, flowState.destination == .activation {
            flowDestination.wrappedValue = nil
          }
          if case .antenna = previous, current == nil { setupAccessNumber = nil }
          if case .reader = current {
            setupAccessNumber = nil
            if case .setupCard = presentedRoute { presentedRoute = nil }
          }
        }
        .onChange(of: automaticActivation, initial: true) { _, insertion in
          if let insertion { startReaderActivation(insertion) }
        }
        .onValueChange(of: cardSelection.kind) { _ in
          if !hasReaderIdentity {
            flowDestination.wrappedValue = nil
            if case .setupCard = presentedRoute {
              presentedRoute = .setupCard(correcting: false)
            } else {
              presentedRoute = nil
            }
          }
          DocumentRegistry.shared.clearAntennaActivation()
          setupAccessNumber = nil
          entryKindChangePending = !cardAccessNumberEntry.isEmpty
          cardAccessNumberEntry = ""
          model.invalidateCardStatus()
          refreshRegistration()
          synchronizeIdentityState()
        }
        .task(id: readerHolderReadKey) {
          let holders = await readerModel?.holders() ?? []
          guard !Task.isCancelled else { return }
          readerHolders = holders
          #if REFINEID_LOCAL_CARD
            if !holders.isEmpty {
              primingModel.clearFailure()
            }
          #endif
        }
        .modifier(
          SafariWebEidExtensionStatus.Observer(
            eligible: isSafariExtensionGuideEligible,
            status: safariExtensionStatus
          )
        )
      #endif
      .onValueChange(of: hasIdentity) { registered in
        if registered {
          finishBrowserRegistration(succeeded: true)
        } else {
          synchronizeIdentityState()
        }
      }
      #if os(iOS)
        .onReceive(
          NotificationCenter.default.publisher(
            for: VirtualIDCardOverlayNotification.editorDidDismiss)
        ) { _ in
          isCardAccessNumberFieldFocused = false
        }
      #endif
      .onValueChange(of: isCardAccessNumberEntryComplete) { complete in
        guard !complete else { return }
        #if os(iOS)
          if isDemonstration {
            demoMode.forgetIdentity()
          }
        #endif
      }
      .onValueChange(of: cardAccessNumberEntry) { entered in
        if entryKindChangePending {
          entryKindChangePending = false
          return
        }
        model.invalidateCardStatus()
        if !entered.isEmpty {
          #if os(iOS)
            DocumentRegistry.shared.clearAntennaActivation()
          #endif
          model.clearFailure()
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(
          for: CardCredentialStore.cardAccessNumberDidInvalidate)
      ) { _ in
        model.refresh()
        setupAccessNumber = nil
        cardAccessNumberEntry = ""
        #if os(iOS)
          DocumentRegistry.shared.clearAntennaActivation()
        #endif
        model.invalidateCardStatus()
        isCardAccessNumberFieldFocused = true
      }
  }

  internal func forgetCurrentIdentity() async {
    #if os(iOS)
      if isDemonstration {
        demoMode.forgetIdentity()
        clearEntries()
        return
      }
    #endif
    #if os(iOS) && REFINEID_LOCAL_CARD
      AntennaTravelCache.shared.clear()
      AntennaTravelCache.discardPreview()
    #endif
    // Leave the identity screen in the same main-actor turn as the local
    // reset. Closing remote sessions can take longer.
    isRegistered = false
    synchronizeIdentityState()
    clearEntries()
    await model.forgetEverything()
  }

  #if os(iOS)
    @ViewBuilder
    internal func routeView(_ route: Route) -> some View {
      switch route {
      #if FEATURE_DOCUMENT_VERIFICATION
        case .verifyDocuments:
          VerifyDocumentView()
      #endif

      case .remoteAccess:
        RappPairingView()

      case .setupCard(let correcting):
        #if REFINEID_LOCAL_CARD
          SetupAuthenticationView(
            isBusy: model.isConnecting || primingModel.isRunning,
            correcting: correcting,
            onStart: connectIdentityCard
          )
        #else
          EmptyView()
        #endif
      }
    }

    private func activationForm(for target: DocumentRegistry.ActivationTarget) -> some View {
      let evidence: DocumentRegistry.AntennaActivation?
      switch target {
      case .antenna(let pending):
        evidence = pending
      case .reader:
        evidence = nil
      }
      return CardManagementView(
        readerCardIsPresent: evidence == nil,
        activationRequired: true,
        cardAccessNumber: evidence == nil ? nil : managementNumber,
        activation: evidence?.classification,
        activationNeeds: DocumentRegistry.shared.pendingActivationNeeds,
        pinLengths: evidence?.lengths,
        onActivationSucceeded: activationSucceeded
      )
      .id(evidence == nil ? DocumentRegistry.shared.readerForm : nil)
    }

    @ViewBuilder
    internal func destinationView(
      _ destination: CardSetupStateMachine.Destination
    ) -> some View {
      switch destination {
      case .activation:
        #if DEBUG
          let _: Void = DebugConsole.emit("navigation-destination: activation")
        #endif
        if let target = DocumentRegistry.shared.activationTarget {
          activationForm(for: target)
            .activationBack { flowDestination.wrappedValue = nil }
        }

      case .pinManagement:
        #if DEBUG
          let _: Void = DebugConsole.emit("navigation-destination: PIN management")
        #endif
        CardManagementView(
          readerCardIsPresent: hasReaderIdentity,
          activationRequired: false,
          cardAccessNumber: hasReaderIdentity ? nil : managementNumber,
          activation: nil,
          activationNeeds: nil,
          pinLengths: managementLengths,
          onActivationSucceeded: nil
        )
        .id(DocumentRegistry.shared.readerForm)

      case .signDocuments:
        DocumentSigningView(
          transport: hasReaderIdentity ? .reader : .nearField,
          cardAccessNumber: hasReaderIdentity ? nil : managementCardAccessNumber
        )
        .id(CardSetupStateMachine.Destination.signDocuments)
      }
    }
  #endif
}
