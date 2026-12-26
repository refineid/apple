// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import Combine
  import CryptoTokenKit
  import SwiftUI

  /// Observes reader identities from the selected physical or virtual backend.
  ///
  /// A newly appearing activated reader card starts one bounded retry-counter
  /// probe for the shared health key. There is no card-presence polling.
  @MainActor
  internal final class ReaderIdentityModeModel: ObservableObject {
    /// The source and revision of the identity read requested by the view.
    internal enum HolderReadKey: Equatable {
      case demo(holderName: String)
      case inactive
      case readerSlot(document: DocumentID, generation: Int)
      case tokens(identifiers: [String], generation: Int)

      /// A token can appear or disappear before the watcher callback reaches the main actor.
      internal func accepts(
        current: Self, requested: [String], listed: [String]
      ) -> Bool {
        guard self == current, requested == listed else { return false }
        switch self {
        case .readerSlot:
          return true
        case .tokens(let identifiers, _):
          return identifiers == requested
        case .inactive, .demo:
          return false
        }
      }
    }

    // MARK: Static Computed Properties

    /// Whether the platform is presenting a contact reader slot at all.
    ///
    /// A reader identity cannot exist without a reader. Asking the slot
    /// manager is a physical fact, where the token arithmetic below is
    /// an inference -- and an inference with a window in it: `ctkd`
    /// publishes a freshly minted NFC token before `registerSmartCard`
    /// has put it in the persistent list, so for a second after every
    /// setup that token looks exactly like a reader token. That window
    /// is what flashed a USB-C reader screen at a holder who had no
    /// reader attached.
    ///
    /// The built-in NFC slot exists only while a session is open and
    /// carries "NFC" in its name; a reader slot carries the reader's.
    private static var hasReaderSlot: Bool {
      guard let manager = TKSmartCardSlotManager.default else { return false }
      return manager.slotNames.contains { name in
        CardTransport.transport(forSlotNamed: name) == .reader
      }
    }

    // MARK: Properties

    /// The live reader tokens by identifier, including ones minted
    /// before this build, in a stable order.
    ///
    /// Named rather than counted: each identifier is one this model has
    /// already proved live and reader-backed, which is what makes it
    /// safe to ask the keychain about. A broad token search is active
    /// on iOS - it was measured opening a "Ready to Scan" sheet - and
    /// what wakes the field is a registered token that has to be minted
    /// to answer at all. A token already live answers from what it
    /// published.
    @Published private var liveReaderTokenIdentifiers: [String] = []

    /// Monotonically increasing revision of the reader tokens.
    @Published private var generation = 0

    /// Whether the reader slot holds a card the system reports ready,
    /// read from the slot itself rather than inferred from a token.
    private var retryReader: DocumentRegistry.SoleReader?
    @Published private var readerCardIsReady = false

    /// The slot observation, alive for the model's lifetime.
    private var readinessObservation: AnyCancellable?

    /// Watches physical token publication and removal.
    private let watcher = TKTokenWatcher()

    /// Session-only health shared by every PIN-management shortcut.
    private let retryHealth = CredentialRetryHealth.shared

    /// One-shot removal handlers already installed for token IDs.
    private var removalHandlers: Set<String> = []

    // MARK: Computed Properties

    /// Number of live reader tokens.
    internal var liveReaderTokenCount: Int {
      if DemoMode.shared.isActive {
        return DemoMode.shared.isReaderCardPresent ? 1 : 0
      }
      return liveReaderTokenIdentifiers.count
    }

    /// Whether an inserted reader card published the authoritative empty
    /// token that means its factory credentials still require activation.
    internal var hasActivationRequiredCard: Bool {
      if DemoMode.shared.isActive {
        return DemoMode.shared.isReaderCardPresent
          && DemoMode.shared.activationNeeds.any
      }
      return liveReaderTokenIdentifiers.contains(
        where: ActivationTokenIdentity.recognizes(tokenID:)
      )
    }

    /// Whether the setup form must be replaced by reader identity controls.
    internal var isActive: Bool {
      if DemoMode.shared.isActive {
        return DemoMode.shared.isReaderCardPresent
      }
      return !liveReaderTokenIdentifiers.isEmpty || readerCardIsReady
    }

    /// Changes whenever the identities rendered by the shared reader view change.
    internal var holderReadKey: HolderReadKey {
      if DemoMode.shared.isActive {
        return isActive ? .demo(holderName: DemoMode.shared.holderName) : .inactive
      }
      if liveReaderTokenIdentifiers.isEmpty {
        let registry = DocumentRegistry.shared
        guard readerCardIsReady, registry.insertions.count == 1,
          let insertion = registry.insertions.values.first, registry.reader.isCurrent(insertion)
        else { return .inactive }
        return .readerSlot(document: insertion.documentID, generation: generation)
      }
      return .tokens(identifiers: liveReaderTokenIdentifiers, generation: generation)
    }

    /// The app-owned token identifiers currently listed by the watcher.
    private var listedCardTokenIdentifiers: [String] {
      watcher.tokenIDs.filter(CardTokenNamespace.isLocalCardToken(tokenIdentifier:)).sorted()
    }

    // MARK: Lifecycle

    internal init() {
      if !DemoMode.shared.isActive {
        watcher.setInsertionHandler(Self.insertionHandler(for: self))
        readerCardIsReady = CardPresence.shared.isReaderCardReady
        readinessObservation = CardPresence.shared.$isReaderCardReady
          .receive(on: DispatchQueue.main)
          .sink { [weak self] ready in
            self?.readerCardReadinessChanged(ready)
          }
      }
    }

    // MARK: Static Functions

    /// Builds a ctkd callback with no inherited main-actor isolation.
    ///
    /// `TKTokenWatcher` invokes this block on its XPC queue. Constructing the
    /// block directly inside this main-actor type makes Swift trap before its
    /// body can enqueue the intended actor hop.
    nonisolated private static func insertionHandler(
      for model: ReaderIdentityModeModel
    ) -> @Sendable (String) -> Void {
      { [weak model] tokenIdentifier in
        guard CardTokenNamespace.isLocalCardToken(tokenIdentifier: tokenIdentifier) else {
          return
        }
        Task { @MainActor [weak model] in
          model?.refresh()
        }
      }
    }

    /// Builds a ctkd removal callback without main-actor isolation.
    nonisolated private static func removalHandler(
      for model: ReaderIdentityModeModel
    ) -> @Sendable (String) -> Void {
      { [weak model] removedTokenIdentifier in
        Task { @MainActor [weak model] in
          model?.tokenWasRemoved(removedTokenIdentifier)
        }
      }
    }

    /// The names the published tokens carry.
    nonisolated private static func publishedNames(_ identifiers: [String]) async -> [String] {
      await Task.detached(priority: .utility) {
        identifiers.compactMap { identifier in
          PublishedIdentityName.name(ofTokenIdentifier: identifier)
        }
      }.value
    }

    #if REFINEID_LOCAL_CARD
      /// The holder's name read straight off the card in a reader, for a
      /// card the system has published no token for.
      ///
      /// The read takes its turn on the reader holder's chain, the one the
      /// phone's remote serving and the app's own card work share, and
      /// reuses the channel held there. A session of its own would contend
      /// with the one the phone holds open for a connected computer, and
      /// the read would come back empty. A contact reader reaches the card
      /// without PACE, so no card access number is needed.
      nonisolated private static func holderNameFromReader() async -> String? {
        guard let choice = await DocumentRegistry.shared.soleReader else { return nil }
        let read = await RappReaderSessionHolder.shared.execute(
          choice: choice, cardAccessNumber: nil
        ) {
          operations, _ in
          // Citizen activation classification needs the certificate date. Keep the
          // leaf inside this session until both activation and publication pass.
          guard let certificate = try? operations.readCertificate(.authentication),
            operations.canPublishCertificate(.authentication, leaf: certificate)
          else {
            return .refusedBeforeCredentialTransmit(.certificateUnavailable)
          }
          return .result(certificate)
        }
        guard case .connected(.result(let certificate)) = read else { return nil }
        return DistinguishedName.holderLine(fromCertificate: certificate)
      }
    #endif

    // MARK: Functions

    /// Returns holder names without exposing the backend to the view.
    ///
    /// A published token names the holder from what it published. A
    /// reader card without one is read directly: the slot is the fact
    /// that a card is there, and a token is only the shortcut to it.
    internal func holderNames() async -> [String] {
      let source = holderReadKey
      let identifiers: [String]
      switch source {
      case .demo(let holderName):
        return [holderName]

      case .inactive:
        return []

      case .readerSlot:
        #if REFINEID_LOCAL_CARD
          await ReaderTokenPublication.shared.awaitPublication()
          guard !Task.isCancelled, holderReadKey == source else { return [] }
          identifiers = listedCardTokenIdentifiers
        #else
          return []
        #endif

      case .tokens(let published, _):
        guard !Task.isCancelled, listedCardTokenIdentifiers == published else { return [] }
        identifiers = published
      }
      let names: [String]
      if identifiers.isEmpty {
        #if REFINEID_LOCAL_CARD
          names = await Self.holderNameFromReader().map { [$0] } ?? []
        #else
          return []
        #endif
      } else {
        names = await Self.publishedNames(identifiers)
      }
      guard !Task.isCancelled,
        source.accepts(
          current: holderReadKey, requested: identifiers, listed: listedCardTokenIdentifiers)
      else { return [] }
      return names
    }

    /// Lists live reader tokens when a reader slot is present.
    internal func refresh() {
      generation &+= 1
      if DemoMode.shared.isActive {
        liveReaderTokenIdentifiers = []
        return
      }
      guard Self.hasReaderSlot else {
        let hadReaderTokens = !liveReaderTokenIdentifiers.isEmpty
        if hadReaderTokens {
          retryHealth.clear()
        }
        liveReaderTokenIdentifiers = []
        return
      }
      let refineIDTokenIdentifiers = listedCardTokenIdentifiers

      let reader = DocumentRegistry.shared.soleReader
      let cardAppearanceChanged =
        refineIDTokenIdentifiers != liveReaderTokenIdentifiers || retryReader != reader
      retryReader = reader
      liveReaderTokenIdentifiers = refineIDTokenIdentifiers

      if cardAppearanceChanged {
        if reader == nil || liveReaderTokenIdentifiers.isEmpty || hasActivationRequiredCard {
          retryHealth.clear()
        } else {
          retryHealth.refreshFromReader()
        }
      }

      for tokenIdentifier in liveReaderTokenIdentifiers {
        observeRemoval(of: tokenIdentifier)
      }
    }

    /// Refreshes the UI when one physical token leaves.
    private func observeRemoval(of tokenIdentifier: String) {
      guard removalHandlers.insert(tokenIdentifier).inserted else { return }
      watcher.addRemovalHandler(
        Self.removalHandler(for: self),
        forTokenID: tokenIdentifier
      )
    }

    /// Applies one removal only after the callback has reached the main actor.
    private func tokenWasRemoved(_ tokenIdentifier: String) {
      removalHandlers.remove(tokenIdentifier)
      refresh()
    }

    /// The slot's word on the reader card changed.
    private func readerCardReadinessChanged(_ ready: Bool) {
      guard ready != readerCardIsReady else { return }
      readerCardIsReady = ready
      generation &+= 1
      if !ready, liveReaderTokenIdentifiers.isEmpty {
        retryHealth.clear()
      }
    }
  }

#endif
