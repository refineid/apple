// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit
  import CardCore
  import RappRequester
  import SwiftUI
  import UniformTypeIdentifiers

  /// The Mac window: whether the card can log you in, and signing a
  /// document with it.
  ///
  /// It stays small. The login row does zero card I/O - it reads only
  /// what `ctkd` has already published. Once that identity is ready, the
  /// health key starts one short retry-counter probe. It never polls and
  /// never delays identity presentation or signing controls.
  ///
  /// Signing lives here rather than in a window of its own: dropping a
  /// document on the app is the thing a holder will try, and the app
  /// they dropped it on should be the one that signs it.
  internal struct StatusView: View {
    private static let spacing: CGFloat = 14

    /// The narrowest the window may be, which grows with the text
    /// inside it so a larger size widens the window instead of
    /// wrapping every label in it.
    @ScaledMetric(relativeTo: .body)
    private var minimumWidth: CGFloat = 560

    /// The height of the status row, tall enough for the PIN codes key
    /// so the row keeps one height whether a card is in the reader or not.
    @ScaledMetric(relativeTo: .title2)
    internal var statusRowHeight: CGFloat = 32

    internal let model = LoginIdentityModel.shared
    #if FEATURE_DOCUMENT_VERIFICATION
      @Environment(\.openWindow)
      private var openWindow
      internal let openedDocuments = PendingOpenedDocuments.shared
    #endif
    @ObservedObject internal var retryHealth = CredentialRetryHealth.shared
    @ObservedObject internal var cardPresence = CardPresence.shared
    @ObservedObject private var demoMode = DemoMode.shared
    #if REFINEID_REMOTE_CARD
      internal let remoteRegistry = PersistentTokenRegistry.shared
    #endif
    @State private var signing = SignDocumentModel()

    /// The cards in this Mac's readers and the one the holder chose.
    internal let selection = CardSelection.shared

    /// Notices a card waiting to be taken into use, and carries the
    /// model its activation form works through.
    internal let activation = ActivationWatch.shared
    #if FEATURE_CONTACTLESS
      @State private var submittedPrompt: SealedCardSection.Submission?
    #endif
    @State private var format = SignatureFormat.pades

    /// The signing state, readable by the split-out outcome section.
    internal var signingModel: SignDocumentModel { signing }

    #if FEATURE_CONTACTLESS
      /// Whether a submitted contactless CAN is awaiting its verdict.
      internal var isOfferingNumber: Bool { !demoMode.isActive && submittedPrompt != nil }

      /// Sealed contactless CAN prompt bound to this view's state.
      internal var sealedCardView: some View {
        let visible = submittedPrompt.map { [$0.prompt] } ?? accessPrompts
        return ForEach(visible, id: \.insertionID) { event in
          if visible.count > 1 { Text(verbatim: event.slotName) }
          SealedCardSection(submitted: $submittedPrompt, prompt: event)
        }
      }
    #endif

    internal var body: some View {
      VStack(alignment: .leading, spacing: Self.spacing) {
        statusForm
        if demoMode.isActive {
          CardSetupFooter(isDemonstration: true)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .windowResizeAnchor(.top)
      .padding()
      .frame(minWidth: minimumWidth, alignment: .leading)
      .task {
        #if FEATURE_CONTACTLESS
          SealedCardSection.withdrawOfferedNumber()
        #endif
      }
      .onAppear(perform: handleAppear)
      .onChange(of: availability) { _, now in
        react(to: now)
      }
      .onChange(of: systemAvailability) { _, _ in
        observeActivation()
      }
      .onChange(of: demoMode.isActive) { _, active in
        if active {
          react(to: availability)
          observeActivation()
          seedVirtualRequestIfNeeded()
        }
      }
      .onChange(of: demoMode.revision) { _, _ in
        react(to: availability)
        observeActivation()
        seedVirtualRequestIfNeeded()
      }
      #if FEATURE_CONTACTLESS
        .onReceive(cardPresence.$occupiedReaderSlotNames) { occupied in
          submittedPrompt?.update(occupied: occupied, lift: nil)
        }
        .onReceive(cardPresence.readerLifts) { lift in
          submittedPrompt?.update(occupied: cardPresence.occupiedReaderSlotNames, lift: lift)
        }
        .onChange(of: isOfferingNumber || awaitingAccessNumber || awaitsPassportAccess) { _, _ in
          observeActivation()
        }
      #endif
      .onChange(of: activation.defersRemoval) { wasDeferred, isDeferred in
        guard wasDeferred, !isDeferred, availability == .noCard else { return }
        react(to: .noCard)
      }
      .onChange(of: signingRouteBlocked) { _, blocked in
        // A phone can change readers while the holder is choosing files.
        // Only the card evidence belongs to the old route.
        guard blocked, !signing.working else { return }
        signing.cardRemoved()
      }
      .modifier(safariExtensionObserver)
      #if FEATURE_DOCUMENT_VERIFICATION
        .onChange(of: openedDocuments.revision) { _, _ in drainPendingOpenedDocuments() }
        .onChange(of: showsReadySection) { _, _ in drainPendingOpenedDocuments() }
        .onChange(of: signing.canEditQueue) { _, _ in drainPendingOpenedDocuments() }
      #endif
      .onDisappear(perform: handleDisappear)
      .announcesOutcome(activation.management.failure)
      .announcesOutcome(activation.management.notice)
    }

    internal var documentSection: some View {
      StatusDocumentSection(
        signing: signing, format: $format, offersSigning: documentControls.offersSigning,
        onChoose: choose, onAccept: accept
      )
      .disabled(!signing.canEditQueue)
      .padding(Self.readySpacing)
      .overlay { panelOutline }
    }

    @ViewBuilder internal var readySection: some View {
      let controls = documentControls
      if controls.offersSigning {
        StatusSignatureSection(
          signing: signing, format: $format,
          target: selection.target
        )
        .disabled(!signing.canEditQueue)
      }
      if !controls.actions.isEmpty {
        StatusActionBar(
          signing: signing, controls: documentControls, canSign: canSign, onSign: { sign() }
        )
        .padding(.top, Self.readySpacing)
      }
    }

    private func handleAppear() {
      #if FEATURE_DOCUMENT_VERIFICATION
        MacAppDelegate.openStatusWindow = { [openWindow] in
          openWindow(id: RefineIDApp.statusWindowID)
        }
        drainPendingOpenedDocuments()
      #endif
      model.refresh()
      react(to: availability)
      observeActivation()
      if demoMode.isActive {
        seedVirtualRequestIfNeeded()
      }
      #if DEBUG
        let targets = DebugSampleDocuments.targetDocuments()
        if !targets.isEmpty, signing.queued.isEmpty {
          _ = accept(targets)
        } else if DebugSampleDocuments.isEnabled(), signing.queued.isEmpty {
          _ = accept(DebugSampleDocuments.seeded())
        }
      #endif
    }

    private func seedVirtualRequestIfNeeded() {
      guard DemoMode.shared.isActive,
        DemoMode.shared.state.device.pendingSigningRequest,
        signing.queued.isEmpty,
        signing.pending == nil
      else { return }
      _ = accept([Self.demoDocumentURL()])
    }

    private func observeActivation() {
      #if FEATURE_CONTACTLESS
        let paused = isOfferingNumber || awaitingAccessNumber || awaitsPassportAccess
      #else
        let paused = false
      #endif
      activation.observe(availability: systemAvailability, paused: paused)
    }

    /// Clears what a card took with it, and keeps the stored-number flag
    /// current.
    private func react(to availability: IdentityAvailability) {
      switch availability {
      case .ready:
        retryHealth.refreshFromReaderIfNeeded()

      case .cardWithoutIdentity:
        retryHealth.clearIfUnbound()
        safariExtensionStatus.reset()

      case .noCard:
        // A CCID protocol reset can publish this between T=Any and its
        // successful T=0/T=1 fallback. Defer removal cleanup until the
        // card operation itself has ended.
        guard !activation.defersRemoval, !signing.working else { return }
        retryHealth.clearIfUnbound()
        safariExtensionStatus.reset()
        signing.cardRemoved()
      // The offered access number deliberately survives this state:
      // a contactless card leaves the field between taps, and the
      // offer exists to serve the next tap. Withdrawing it here once
      // deleted the number in the moment between lifting the card
      // and laying it back, so the mint it was typed for read
      // nothing. Launch and quit are where it is withdrawn.
      }
    }

    /// Takes a dropped document of any type: a PDF is signed in place
    /// by default, anything else travels in an ASiC-E container.
    ///
    /// The shape is decided by the whole pile and not by what just
    /// arrived. Dropping one PDF onto a spreadsheet already waiting
    /// would otherwise leave PAdES chosen for a set that cannot take
    /// it, and the card would be asked before the spreadsheet refused.
    internal func accept(_ urls: [URL]) -> Bool {
      // The chooser can outlive the card that opened the drop area.
      guard !urls.isEmpty, signing.canEditQueue else { return false }
      signing.accept(urls)
      format = Self.sharedFormat(for: signing.queued)
      return true
    }

    /// Opens the chooser, which may pick several documents to pile.
    private func choose() {
      let panel = NSOpenPanel()
      panel.allowsMultipleSelection = true
      guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
      _ = accept(panel.urls)
    }

    /// Signs, then asks where the signature goes.
    ///
    /// The panel opens once the signature is finished in memory, so
    /// the name it proposes carries the best signature time.
    private func sign() {
      guard canSign, let source = signing.pending else { return }
      // Several documents take one container between them, so they ask
      // for one file. Several PDFs each keep their own signature
      // inside themselves, so those ask for a folder.
      let documents = signing.queued
      let chosenFormat = format
      let several = documents.count > 1
      let separately = several && format == .pades
      let request = CardRequest()
      let local = asksLocalPin2
      let entered = local ? promptForPin2() : ""
      guard let entered, local == asksLocalPin2, confirmsSelection(request) else { return }
      let input = SignDocumentModel.Pin2Input(
        entry: local ? Pin2Entry(digits: entered) : nil,
        demoDigits: local && DemoMode.shared.isActive ? entered : "")
      #if DEBUG
        // An unattended destination never asks, so one that is an
        // original is refused before the card is touched.
        if !separately, let unattended = SignedOutput.unattendedDestination(),
          SignDocumentModel.isOriginal(unattended, among: documents)
        {
          signing.report(String(localized: "The signed document cannot replace the original."))
          return
        }
      #endif
      let file: SignDocumentModel.DestinationChoice = { signed, typedName in
        await SignedOutput.chooseFile(
          for: documents, format: chosenFormat, signed: signed, typedName: typedName
        )
      }
      request.start {
        guard local == asksLocalPin2, confirmsSelection(request), signing.queued == documents,
          format == chosenFormat
        else { return }
        signing.beginAction()
        if separately {
          await signing.signAll(
            pin2: input, format: chosenFormat
          ) {
            await SignedOutput.chooseFolder(startingAt: source.deletingLastPathComponent())
          }
        } else if several {
          await signing.signTogether(pin2: input, destination: file)
        } else {
          await signing.sign(
            pin2: input, format: chosenFormat,
            destination: file
          )
        }
        retryHealth.reprobeIfSelected(request.retries)
        if !separately, signing.lastActionSignedSomething {
          signing.clearQueue()
        }
      }
    }

    // PIN 2 for a paired phone is collected on that phone, not here, for
    // every signature or batch, and kept no longer. A local reader
    // collects PIN 2 in this window. The Mac does not send PIN 2.
  }

#endif
