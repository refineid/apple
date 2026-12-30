// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import SwiftUI

  /// Hosts the one credentials surface and the reader identity model
  /// that lights up its reader states.
  internal struct ReaderIdentityRootView: View {
    private enum HomeDocument {
      case local
      #if REFINEID_REMOTE_CARD
        case remote(RemoteTravelPresentation)
      #endif
    }

    @Environment(\.scenePhase)
    private var scenePhase

    @StateObject private var model = ReaderIdentityModeModel()
    @ObservedObject private var authorizationInbox = RappAuthorizationInbox.shared
    @ObservedObject private var webEidCoordinator = IOSWebEidCoordinator.shared

    @StateObject private var cardSelection = OrganizationCardStore.Selection(
      defaults: .standard, organizationSupported: OrganizationCardSupport.isEnabled)
    @State private var enteredPin = ""
    @State private var selectedTravelDocument: DocumentID?
    @State private var homeDocument: HomeDocument?

    private var travelRoute: ReaderTravelRoute {
      ReaderTravelRoute(
        registry: .shared, offersNearField: SupportedCardTransports.offersNearField)
    }

    private var travelMenu: some View {
      Menu("Card", systemImage: "ellipsis.circle") {
        let options = travelRoute.menuDocuments
        if options.count == 1, let tab = options.first {
          Button("Travel Document", systemImage: "person.text.rectangle") {
            selectedTravelDocument = tab.documentID
          }
        } else {
          Section("Travel Document") {
            ForEach(options, id: \.documentID) { tab in
              Button {
                selectedTravelDocument = tab.documentID
              } label: {
                Text(verbatim: tab.slotName)
              }
            }
          }
        }
      }
      .accessibilityIdentifier("readerDocumentMenu")
    }

    @ViewBuilder private var credentials: some View {
      #if REFINEID_REMOTE_CARD
        // The paired phone can advertise a scanner after the toolbar is built.
        let scanner = RemoteTravelScanner(.standalone)
      #endif
      CardCredentialsView(readerModel: model) {
        guard scenePhase == .active, homeDocument == nil else { return }
        homeDocument = .local
      }
      .toolbar {
        if !travelRoute.menuDocuments.isEmpty {
          ToolbarItem(placement: .topBarTrailing) { travelMenu }
        }
        #if REFINEID_REMOTE_CARD
          if let scanner {
            ToolbarItem(placement: .topBarTrailing) {
              travelControl(scanner)
                .accessibilityIdentifier("remoteTravelDocument")
            }
          }
        #endif
      }
      .navigationDestination(item: $selectedTravelDocument) { document in
        if let tab = travelRoute.menuDocuments.first(where: { $0.documentID == document }) {
          ReaderTravelView(tab: tab)
            .id(document)
        }
      }
    }

    internal var body: some View {
      NavigationStack {
        if case .passport(let tab) = travelRoute {
          ReaderTravelView(tab: tab)
            .id(tab.documentID)
        } else if let homeDocument {
          documentContent(homeDocument)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .topBarTrailing) {
                Button(role: .close, action: closeDocument)
                  .accessibilityIdentifier("closeHomeDocument")
              }
            }
        } else {
          credentials
        }
      }
      // Settings can change while a destination covers the setup screen.
      .environmentObject(cardSelection)
      .onValueChange(of: cardSelection.kind) { _ in
        guard !TestCredentialEnvironment.isTestMode else { return }
        OrganizationCardStore.synchronize()
        #if REFINEID_LOCAL_CARD
          HolderCardServing.availabilityChanged()
        #endif
      }
      .onChange(of: DocumentRegistry.shared.soleReader) { _, _ in
        model.refresh()
      }
      .onChange(of: travelRoute) { _, route in
        if case .passport = route { closeDocument() }
        if !route.menuDocuments.contains(where: { $0.documentID == selectedTravelDocument }) {
          selectedTravelDocument = nil
        }
      }
      .onAppear {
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
            HolderCardServing.availabilityChanged()
          #endif
          authorizationInbox.removeStaleNotifications()
          webEidCoordinator.checkExternalCancellation()
        } else {
          closeDocument()
          TravelDocumentModel.shared.clearAll()
          if scenePhase == .background { webEidCoordinator.dismissCompletedIfNeeded() }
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

    @ViewBuilder
    private func documentContent(_ document: HomeDocument) -> some View {
      switch document {
      case .local:
        TravelDocumentView()
      #if REFINEID_REMOTE_CARD
        case .remote(let opening):
          RemoteTravelView(opening: opening) {
            guard case .remote(let current) = homeDocument, current === opening else { return }
            closeDocument()
          }
      #endif
      }
    }

    private func closeDocument() {
      #if REFINEID_REMOTE_CARD
        if case .remote(let opening) = homeDocument { opening.reads.clear() }
      #endif
      homeDocument = nil
    }

    #if REFINEID_REMOTE_CARD
      @ViewBuilder
      private func travelControl(_ scanner: RemoteTravelScanner) -> some View {
        let label = Label("Travel Document", systemImage: "person.text.rectangle")
        if UIDevice.current.userInterfaceIdiom == .phone {
          Button {
            guard scenePhase == .active, homeDocument == nil, scanner.isCurrent else { return }
            homeDocument = .remote(RemoteTravelPresentation(scanner: scanner))
          } label: {
            label
          }
        } else {
          RemoteTravelLink(scanner: scanner) { label }
        }
      }
    #endif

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
