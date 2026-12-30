// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

@MainActor
internal final class CardManagementModel: ObservableObject {
  #if os(iOS)
    internal let request: CardRequest
  #endif

  internal let organizationSerial: ChipSerial?

  @Published internal private(set) var report: CredentialProbeReport? {
    didSet { CardRequest.publish(report) }
  }
  @Published internal private(set) var activationNeeds = CardMaintenance.ActivationNeeds(
    pin1: true,
    pin2: true
  )
  @Published internal private(set) var activation: ActivationClassification?
  /// The PIN and PUK lengths of the card the forms act on; the forms are
  /// drawn only once these are known.
  @Published internal private(set) var pinLengths: CardPinLengths?
  @Published internal private(set) var offersActivation = false
  @Published internal var working = false
  @Published internal var failure: String?
  @Published internal var notice: String?

  #if os(macOS) && FEATURE_CONTACTLESS
    internal var activationNumber: (document: DocumentID, offer: AccessNumberOffer)?
  #endif

  private let activationRequired: Bool
  private var nextRefreshIdentifier = 0
  private var activeRefreshIdentifier: Int?

  internal var cardOperationInProgress: Bool {
    working || activeRefreshIdentifier != nil
  }

  @Published internal var transport: CardMaintenance.Transport {
    didSet {
      guard transport != oldValue else { return }
      #if DEBUG
        DebugConsole.emit(
          "card-management: transport changed from \(oldValue) to \(transport); clearing activation offer"
        )
      #endif
      activeRefreshIdentifier = nil
      report = nil
      pinLengths = nil
      if !activationRequired {
        activation = nil
        offersActivation = false
      }
      failure = nil
      notice = nil
    }
  }

  internal let providedNumber: AccessNumberOffer?
  internal private(set) var editorNumber: AccessNumberOffer?
  @Published internal var cardAccessNumber = "" {
    didSet {
      guard oldValue != cardAccessNumber else { return }
      editorNumber = CardAccessNumber(digits: cardAccessNumber).map(AccessNumberOffer.init)
    }
  }
  internal let availableTransports = CardMaintenance.availableTransports

  internal var unreadableCardMessage: String {
    if transport == .nearField {
      return String(
        localized:
          "The card could not be read over NFC. Check its card access number and try again.")
    }
    #if os(iOS)
      if request.isCurrent { return String(localized: "Could not read the card.") }
    #endif
    return String(localized: "No readable card. Connect a reader and insert the card.")
  }

  internal init(
    transport: CardMaintenance.Transport?,
    activationRequired: Bool,
    cardAccessNumber: CardAccessNumber?,
    activation: ActivationClassification?,
    activationNeeds: CardActivationNeeds?,
    pinLengths: CardPinLengths?
  ) {
    organizationSerial =
      pinLengths?.numbering == .organization && transport == .nearField
      ? CardMaintenance.selectedOrganizationSerial : nil
    self.activationRequired = activationRequired
    let selected = transport ?? CardMaintenance.preferredTransport
    self.transport = selected
    #if os(iOS)
      request = CardRequest(transport: selected)
    #endif
    self.activation = activation
    self.pinLengths = pinLengths
    if let activationNeeds {
      self.activationNeeds = activationNeeds
      offersActivation = activationRequired && activationNeeds.any
    } else {
      offersActivation = activationRequired
    }
    self.providedNumber = cardAccessNumber.map(AccessNumberOffer.init)
    #if DEBUG
      DebugConsole.emit(
        "card-management: initialized activationRequired=\(activationRequired) "
          + "needs=\(String(describing: activationNeeds)) "
          + "offersActivation=\(offersActivation) transport=\(self.transport)"
      )
    #endif
  }

  internal func cardRemoved() {
    #if os(macOS) && FEATURE_CONTACTLESS
      activationNumber = nil
    #endif
    #if DEBUG
      DebugConsole.emit("card-management: card removed; clearing activation offer")
    #endif
    activeRefreshIdentifier = nil
    report = nil
    if !activationRequired {
      activation = nil
      offersActivation = false
      pinLengths = nil
    }
    failure = nil
    notice = nil
  }

  /// Reads only the activation classification and the PIN lengths the
  /// activation form needs.
  ///
  /// No retry counter changes; the form is drawn once both are in.
  internal func detectActivation() async {
    guard activationRequired || offersActivation, transport == .reader else { return }
    let detected = await CardMaintenance.readerActivation()
    guard CardRequest.acceptsResult else { return }
    guard activationRequired || offersActivation, transport == .reader else { return }
    activation = detected?.activation
    pinLengths = detected?.pinLengths
  }

  internal func refresh() async {
    #if os(macOS)
      let request = CardRequest.current ?? CardRequest()
    #endif
    await CardRequest.$current.withValue(request) { await readSnapshot(preservingOutcome: false) }
  }

  internal func finishMutation(_ snapshot: CardMaintenance.Snapshot?) async {
    if let snapshot {
      apply(snapshot, preservingOutcome: true)
      return
    }
    #if os(macOS)
      guard let request = CardRequest.current, request.isCurrent,
        request.retries != nil, !DemoMode.shared.isActive
      else { return }
      report = nil
      await readSnapshot(preservingOutcome: true)
    #endif
  }

  private func readSnapshot(preservingOutcome: Bool) async {
    guard !cardOperationInProgress, canContactCard else { return }
    #if DEBUG
      DebugConsole.emit(
        "card-management: refresh started; offersActivation=\(offersActivation) transport=\(transport)"
      )
    #endif
    nextRefreshIdentifier &+= 1
    let refreshIdentifier = nextRefreshIdentifier
    activeRefreshIdentifier = refreshIdentifier
    if preservingOutcome {
      let fresh = await CardMaintenance.credentialReport(transport: .reader, cardAccessNumber: nil)
      guard activeRefreshIdentifier == refreshIdentifier else { return }
      activeRefreshIdentifier = nil
      if CardRequest.acceptsResult { report = fresh }
      return
    }
    clearOutcome()
    let result = await CardMaintenance.snapshot(
      transport: transport,
      cardAccessNumber: offeredCardAccessNumber
    )
    guard activeRefreshIdentifier == refreshIdentifier else { return }
    activeRefreshIdentifier = nil
    guard CardRequest.acceptsResult else { return }
    guard let result else {
      #if DEBUG
        DebugConsole.emit("card-management: refresh failed; clearing activation offer")
      #endif
      report = nil
      if !activationRequired {
        offersActivation = false
      }
      failure = unreadableCardMessage
      return
    }
    apply(result, preservingOutcome: false)
  }

  /// Removes feedback that belongs to the previously selected operation.
  internal func clearOutcome() {
    failure = nil
    notice = nil
  }

  internal func activate(
    entry: String,
    newPin1: String?,
    newPin2: String?
  ) async -> Bool {
    guard beginCardOperation(.activate) else { return false }
    guard let scheme = activation?.scheme else {
      failure = String(localized: "The card could not be classified for activation.")
      return false
    }
    working = true
    failure = nil
    notice = nil
    let execution = await CardMaintenance.activate(
      request: CardMaintenance.ActivationRequest(
        entry: entry,
        newPin1: newPin1,
        newPin2: newPin2,
        scheme: scheme,
        needs: activationNeeds
      ),
      transport: transport,
      cardAccessNumber: offeredCardAccessNumber
    )
    working = false
    guard CardRequest.acceptsResult else { return false }
    guard let execution else {
      failure = String(localized: "The card could not be classified for activation.")
      return false
    }
    _ = describe(execution.activation)
    activationNeeds = execution.remaining
    offersActivation = execution.remaining.any
    return !execution.remaining.any
  }

  internal func apply(
    _ snapshot: CardMaintenance.Snapshot,
    preservingOutcome: Bool
  ) {
    report = snapshot.report
    activation = snapshot.activation
    if !usesOrganizationPACE, let lengths = snapshot.pinLengths {
      pinLengths = lengths
    }
    if let needs = snapshot.activationNeeds {
      activationNeeds = needs
      offersActivation = needs.any
    } else {
      offersActivation = false
    }
    #if DEBUG
      DebugConsole.emit(
        "card-management: applied snapshot needs=\(String(describing: snapshot.activationNeeds)) "
          + "offersActivation=\(offersActivation)"
      )
    #endif
    if !preservingOutcome {
      failure = nil
      notice = nil
    }
  }

}
