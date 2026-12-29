// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

#if REFINEID_LOCAL_CARD && os(iOS)
  import CryptoTokenKit
#endif

extension CardCredentialsView {
  // MARK: Functions

  /// Reads the persistent registration state, on the platform that has it.
  internal func refreshRegistration() {
    #if REFINEID_LOCAL_CARD && os(iOS)
      // A token registration without a stored prime cannot sign.
      isRegistered =
        PhoneCardPrime.isStored
        && TKSmartCardTokenRegistrationManager.default.registeredSmartCardTokens
          .contains { CardTokenNamespace.owns(tokenIdentifier: $0) }
      hasPrimedEstonianCard =
        DocumentRegistry.shared.savedPersonalRegistration?.numbering.isEstonian == true
    #endif
  }

  /// One side-effect-free NFC snapshot decides activation, recovery, and the
  /// healthy path before PIN management opens.
  internal func classifyIdentityCard(for purpose: CardConnectionPurpose) {
    guard let entered = managementCardAccessNumber, !model.isConnecting else { return }
    guard transition(.startManagementClassification) else { return }
    activation = nil
    activationNeeds = nil
    activationPinLengths = nil
    isCardAccessNumberFieldFocused = false
    Task {
      await processClassification(entered: entered, purpose: purpose)
    }
  }

  private func processClassification(
    entered: String,
    purpose: CardConnectionPurpose
  ) async {
    guard let result = await model.connect(cardAccessNumber: entered) else {
      transition(.classificationFailed)
      return
    }
    guard entered == managementCardAccessNumber else {
      model.invalidateCardStatus()
      transition(.classificationFailed)
      return
    }
    handleClassificationResult(result, purpose: purpose)
  }

  private func handleClassificationResult(
    _ result: CardCredentialsModel.ConnectionResult,
    purpose: CardConnectionPurpose
  ) {
    switch result {
    case .activated:
      handleActivated(purpose: purpose)

    case .activationRequired(let activation, let needs, let pinLengths):
      handleActivationRequired(
        activation: activation,
        needs: needs,
        pinLengths: pinLengths)

    case .wrongCardAccessNumber:
      handleWrongCardAccessNumber()

    case .failed:
      transition(.classificationFailed)
    }
  }

  private func handleActivated(purpose _: CardConnectionPurpose) {
    if retryHealth.recovery != nil {
      transition(.classificationRecoveryRequired)
      return
    }
    transition(.classificationActivated)
  }

  private func handleActivationRequired(
    activation: ActivationClassification,
    needs: CardActivationNeeds,
    pinLengths: CardPinLengths
  ) {
    self.activation = activation
    activationNeeds = needs
    activationPinLengths = pinLengths
    transition(.classificationActivationRequired)
  }

  private func handleWrongCardAccessNumber() {
    if !isDemonstration, cardAccessNumberEntry.isEmpty {
      model.forgetCardAccessNumber()
      if hasIdentity {
        Task { await model.forgetEverythingAfterCardMismatch() }
      }
    }
    cardAccessNumberEntry = ""
    isCardAccessNumberFieldFocused = true
    transition(.classificationWrongCardAccessNumber)
  }

  /// Activation succeeded on the card; updates state and dismisses the form.
  internal func activationSucceeded() {
    setupAccessNumber = nil
    activation = nil
    activationNeeds = nil
    activationPinLengths = nil
    model.refresh()
    transition(.activationSucceeded)
  }

  /// Persistent identity is an input event, never an alternate navigation
  /// branch outside the reducer.
  internal func synchronizeIdentityState() {
    if hasIdentity, flowState == .home {
      transition(.identityLoaded)
    } else if !hasIdentity, flowState == .identityHome {
      transition(.identityForgotten)
    }
  }

  /// Completes registration from the operation result instead of waiting for
  /// SwiftUI to observe a separate identity mutation.
  internal func finishBrowserRegistration(succeeded: Bool) {
    if flowState == .registeringBrowser {
      transition(succeeded ? .registrationSucceeded : .registrationFailed)
    } else if succeeded {
      synchronizeIdentityState()
    }
  }

  @discardableResult
  internal func transition(_ event: CardSetupStateMachine.Event) -> Bool {
    switch CardSetupStateMachine.reduce(state: flowState, event: event) {
    case .transitioned(let target):
      flowState = target
      return true

    case .rejected:
      return false
    }
  }

  #if REFINEID_LOCAL_CARD && os(iOS)
    /// Only a personal setup can supply a CAN for the activation form.
    internal func connectIdentityCard(_ entry: CardPriming.SetupEntry) {
      guard !model.isConnecting, !primingModel.isRunning,
        entry.matches(OrganizationCardStore.kind())
      else { return }
      clearEntries()
      if flowState != .home {
        flowState = .home
      }
      guard transition(.startBrowserClassification) else {
        #if DEBUG
          DebugConsole.emit("connectIdentityCard: transition rejected from flowState=\(flowState)")
        #endif
        return
      }
      activation = nil
      activationNeeds = nil
      activationPinLengths = nil
      isCardAccessNumberFieldFocused = false
      model.clearFailure()
      model.invalidateCardStatus()
      Task { @MainActor in
        let travel = TravelDocumentModel.shared
        let lifetime = travel.lifetime
        let antenna = DocumentRegistry.Antenna(in: travel.registry)
        let passport = await primingModel.prime(entry: entry)
        model.refresh()
        if let passport {
          guard transition(.classificationPassport), !Task.isCancelled,
            entry.matches(OrganizationCardStore.kind()), let access = entry.personalAccessNumber(),
            UIApplication.shared.applicationState == .active,
            UIApplication.shared.isProtectedDataAvailable,
            travel.presentPassport(passport, access: access, lifetime: lifetime, antenna: antenna)
          else { return }
          documentRoute = .travelDocument
        } else {
          finishIdentitySetup(entry: entry)
        }
      }
    }

    /// Only the typed personal credential can continue to activation or recovery.
    private func finishIdentitySetup(entry: CardPriming.SetupEntry) {
      guard entry.matches(OrganizationCardStore.kind()) else {
        transition(.classificationFailed)
        return
      }
      let registered = primingModel.lastRunResult == .succeeded
      if registered { isRegistered = true }
      retryHealth.update(primingModel.credentialReport)
      if retryHealth.recovery != nil {
        setupAccessNumber = entry.personalAccessNumber()
        transition(.classificationRecoveryRequired)
        return
      }
      if registered {
        transition(.classificationActivated)
        finishBrowserRegistration(succeeded: true)
        return
      }
      switch primingModel.refusal {
      case .wrongCardAccessNumber:
        cardAccessNumberEntry = ""
        isCardAccessNumberFieldFocused = true
        transition(.classificationWrongCardAccessNumber)
        isCorrectingCardAccessNumber = true

      case .activationRequired(let activation, let needs, let pinLengths):
        setupAccessNumber = entry.personalAccessNumber()
        self.activation = activation
        activationNeeds = needs
        activationPinLengths = pinLengths
        transition(.classificationActivationRequired)

      case .secureChannelTimedOut, nil:
        cardAccessNumberEntry = ""
        transition(.classificationFailed)
      }
    }
  #endif

  /// A live reader identity opens management directly: its card is already present.
  internal func openCardManagement() {
    if hasReaderIdentity || managesOrganizationOverNFC {
      synchronizeIdentityState()
      transition(.openVerifiedManagement)
      return
    }
    guard managementCardAccessNumber != nil, !model.isConnecting else { return }
    synchronizeIdentityState()
    if let activationNeeds, activationNeeds.any {
      transition(.openKnownActivation)
    } else if model.hasVerifiedCardStatus {
      transition(.openVerifiedManagement)
    } else {
      classifyIdentityCard(for: .pinManagement)
    }
  }

  /// Empties the field once it has nothing left to describe.
  internal func clearEntries() {
    setupAccessNumber = nil
    cardAccessNumberEntry = ""
    isCardAccessNumberFieldFocused = false
  }
}
