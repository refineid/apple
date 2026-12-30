// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import SwiftUI

  /// Hosts the one credentials surface and the reader identity model
  /// that lights up its reader states.
  internal struct ReaderIdentityRootView: View {
    @Environment(\.scenePhase)
    private var scenePhase

    @StateObject private var model = ReaderIdentityModeModel()
    @ObservedObject private var authorizationInbox = RappAuthorizationInbox.shared
    @ObservedObject private var webEidCoordinator = IOSWebEidCoordinator.shared

    @StateObject private var cardSelection = OrganizationCardStore.Selection(
      defaults: .standard, organizationSupported: OrganizationCardSupport.isEnabled)
    @State private var enteredPin = ""
    @State private var homeDocument: TravelHome.Source?

    private var travelRoute: ReaderTravelRoute {
      ReaderTravelRoute(registry: .shared)
    }

    private var displayedDocument: TravelHome? {
      if case .passport(let tab) = travelRoute {
        return TravelHome(source: .reader(tab), close: closeDocument)
      }
      guard let homeDocument else { return nil }
      return TravelHome(source: homeDocument, close: closeDocument)
    }

    private var credentials: some View {
      CardCredentialsView(readerModel: model, document: displayedDocument) { source in
        guard scenePhase == .active, homeDocument == nil else { return }
        homeDocument = source
      }
    }

    internal var body: some View {
      NavigationStack {
        credentials
      }
      // Settings can change while a destination covers the setup screen.
      .environmentObject(cardSelection)
      .onValueChange(of: cardSelection.kind) { _ in
        guard !TestCredentialEnvironment.isTestMode else { return }
        OrganizationCardStore.synchronize()
        #if REFINEID_LOCAL_CARD
          AntennaTravelCache.shared.clear()
          HolderCardServing.availabilityChanged()
        #endif
      }
      .onChange(of: DocumentRegistry.shared.soleReader) { _, _ in
        model.refresh()
      }
      .onChange(of: DocumentRegistry.shared.sessionRoute) { _, _ in
        #if REFINEID_LOCAL_CARD
          AntennaTravelCache.shared.clear()
        #endif
        if case .local = homeDocument { closeDocument() }
      }
      .onChange(of: travelRoute) { _, route in
        if case .passport = route { closeDocument() }
        if case .reader(let selected) = homeDocument,
          !route.menuDocuments.contains(where: { $0.documentID == selected.documentID })
        {
          closeDocument()
        }
      }
      .onAppear {
        #if REFINEID_LOCAL_CARD
          AntennaTravelCache.shared.reconcile()
        #endif
        cardSelection.refresh()
        model.refresh()
        PersistentTokenRegistry.shared.refreshPairing()
        webEidCoordinator.start()
      }
      .onOpenURL { url in
        _ = webEidCoordinator.handleOpenURL(url)
      }
      .onValueChange(of: scenePhase) { _ in
        if scenePhase == .active {
          cardSelection.refresh()
          model.refresh()
          PersistentTokenRegistry.shared.refreshPairing()
          #if os(iOS) && REFINEID_LOCAL_CARD
            AntennaTravelCache.shared.reconcile()
            HolderCardServing.availabilityChanged()
          #endif
          authorizationInbox.removeStaleNotifications()
          webEidCoordinator.checkExternalCancellation()
        } else {
          closeDocument()
          TravelDocumentModel.shared.clearAll()
          #if REFINEID_LOCAL_CARD
            AntennaTravelCache.shared.clear()
          #endif
          if scenePhase == .background {
            enteredPin = ""
            DocumentRegistry.shared.clearAntennaActivation()
            webEidCoordinator.dismissCompletedIfNeeded()
          }
        }
      }
      .sheet(
        isPresented: Binding(
          get: { webEidCoordinator.isPresented },
          set: { [nonce = webEidCoordinator.presentedNonce] shown in
            if !shown {
              webEidCoordinator.handleSheetDismissed(for: nonce)
            }
          }
        )
      ) {
        IOSWebEidSheetView(coordinator: webEidCoordinator)
      }
      .onChange(of: authorizationInbox.request?.requestID) { _, _ in
        enteredPin = ""
      }
      .alert(
        authorizationInbox.request?.title ?? "",
        isPresented: Binding(
          get: { authorizationInbox.request != nil },
          set: { shown in
            if !shown, let pending = authorizationInbox.request {
              enteredPin = ""
              authorizationInbox.deny(pending.requestID)
            }
          }
        ),
        presenting: authorizationInbox.request
      ) { req in
        alertActions(for: req)
      } message: { req in
        Text(
          ([req.notice, req.message] as [String?])
            .compactMap(\.self)
            .filter { !$0.isEmpty }
            .joined(separator: "\n"))
      }
    }

    private func closeDocument(_ source: TravelHome.Source) {
      switch source {
      case .local:
        guard case .local = homeDocument else { return }
      case .reader(let tab):
        guard case .reader(let active) = homeDocument, active.documentID == tab.documentID else {
          return
        }
      #if REFINEID_REMOTE_CARD
        case .remote(let opening):
          guard case .remote(let current) = homeDocument, current === opening else { return }
      #endif
      }
      closeDocument()
    }

    private func closeDocument() {
      #if REFINEID_REMOTE_CARD
        if case .remote(let opening) = homeDocument { opening.reads.clear() }
      #endif
      homeDocument = nil
    }

    @ViewBuilder
    private func alertActions(for req: RappAuthorizationRequest) -> some View {
      SecureField(
        req.action.requiresPin2 ? "Signature PIN 2" : "Basic PIN 1",
        text: Binding(
          get: { enteredPin },
          set: { enteredPin = LimitedDigits.pin($0) }
        )
      )
      .keyboardType(.numberPad)
      .textContentType(.none)
      .accessibilityIdentifier(req.action.requiresPin2 ? "rappPin2" : "rappPin1")

      Button("OK") {
        submitPin(for: req)
      }
      .disabled(!isPinValid(enteredPin, for: req.action))
      .accessibilityIdentifier("rappApprove")

      Button("Cancel", role: .cancel) {
        enteredPin = ""
        authorizationInbox.deny(req.requestID)
      }
      .accessibilityIdentifier("rappDeny")
    }

    /// Turns the text field's value into a zeroizing PIN entry and clears
    /// the field; no `String` of the digits outlives this call.
    private func submitPin(for req: RappAuthorizationRequest) {
      defer { enteredPin = "" }
      guard scenePhase == .active else { return }
      if req.action.requiresPin2 {
        guard let entry = Pin2Entry(digits: enteredPin) else {
          authorizationInbox.deny(req.requestID)
          return
        }
        authorizationInbox.approvePin2(req.requestID, pin2: entry)
      } else {
        guard let entry = Pin1Entry(digits: enteredPin) else {
          authorizationInbox.deny(req.requestID)
          return
        }
        authorizationInbox.approvePin1(req.requestID, pin1: entry)
      }
    }

    private func isPinValid(_ pin: String, for action: RappAuthorizationRequest.Action) -> Bool {
      action.requiresPin2 ? Pin2(digits: pin) != nil : Pin1(digits: pin) != nil
    }
  }

#endif
