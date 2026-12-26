// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import CryptoTokenKit
  import Foundation
  import Observation
  import RappRequester

  /// Turns CryptoTokenKit's authoritative token events into the status
  /// window's card state without competing for the first card session.
  ///
  /// An activated card publishes its identity token. A recognized new
  /// card publishes an empty activation token. A transport failure
  /// publishes neither and therefore remains processing rather than
  /// being misreported as a permanent card error.
  @MainActor
  @Observable
  internal final class ActivationWatch {
    private enum State {
      case idle
      case reading
      case recovered
      case awaitsActivation
    }

    /// The one watch the status window uses.
    internal static let shared = ActivationWatch()

    /// Give the system first use of the card before one local read.
    private static let recoverySeconds = 4

    /// How long a card may wait before a local identity read.
    internal static let recoveryLimit: Duration = .seconds(recoverySeconds)

    /// Seconds a card may stay present without an identity before the
    /// row warns.
    private static let settleSeconds = 10

    /// How long a card may settle before the row warns.
    internal static let settleLimit: Duration = .seconds(settleSeconds)

    private var state = State.idle {
      didSet {
        guard state != oldValue else { return }
        settle.cardWithoutIdentity(state == .reading)
        if state != .recovered { CardSelection.shared.local = nil }
      }
    }

    /// Whether the card in the reader has outlasted ``settleLimit``
    /// without an identity.
    private var settled = false

    @ObservationIgnored private lazy var settle = SettleDeadline(
      limit: Self.settleLimit,
      recoveryDelay: Self.recoveryLimit,
      onRecover: { [weak self] in
        await self?.recoverStalledCard()
      },
      onChange: { [weak self] expired in
        self?.settled = expired
      }
    )

    @ObservationIgnored private var latestAvailability = IdentityAvailability.noCard

    @ObservationIgnored private var paused = false

    @ObservationIgnored private var activations: [String: LocalInsertion] = [:]

    private let tokenWatcher = TKTokenWatcher()

    @ObservationIgnored private var managementRefresh: Task<Void, Never>?

    @ObservationIgnored private var managementRefreshID = 0
    @ObservationIgnored private var sourceID = DemoMode.shared.sourceID

    internal private(set) var management = makeManagement()

    internal var awaitsActivation: Bool {
      state == .awaitsActivation
    }

    internal var isReading: Bool {
      state == .reading
    }

    /// Defer removal cleanup while processing the current insertion.
    internal var defersRemoval: Bool {
      isReading || state == .awaitsActivation
    }

    /// Whether a card has stayed present without an identity past the
    /// settle deadline.
    internal var warnsUnavailableCard: Bool { settled && isReading }

    private static func makeManagement() -> CardManagementModel {
      CardManagementModel(
        transport: nil, activationRequired: false, cardAccessNumber: nil,
        activation: nil, activationNeeds: nil, pinLengths: nil)
    }

    /// A new insertion needs a fresh form even in the same reader.
    internal func updateActivations(_ bindings: [String: LocalInsertion]) {
      guard bindings != activations else { return }
      activations = bindings
      if !DemoMode.shared.isActive { replaceManagement() }
      reconcile()
    }

    internal func observe(availability: IdentityAvailability, paused: Bool) {
      latestAvailability = availability
      self.paused = paused

      #if DEBUG
        if DebugActivationPreview.isEnabled() {
          state = .awaitsActivation
          return
        }
      #endif

      reconcile()
    }

    private func replaceManagement() {
      stopManagementRefresh()
      management.cardRemoved()
      sourceID = DemoMode.shared.sourceID
      management = Self.makeManagement()
    }

    private func reconcile() {
      if sourceID != DemoMode.shared.sourceID { replaceManagement() }
      guard !paused else {
        stopManagementRefresh()
        state = .idle
        return
      }

      if DemoMode.shared.isActive {
        if DemoMode.shared.state.card.cardPresent, DemoMode.shared.activationNeeds.any {
          state = .awaitsActivation
          startManagementRefreshIfNeeded()
        } else {
          stopManagementRefresh()
          state = .idle
        }
        return
      }

      if !activations.isEmpty {
        state = .awaitsActivation
        if activations.count == 1 { startManagementRefreshIfNeeded() }
      } else if latestAvailability == .ready {
        stopManagementRefresh()
        state = .idle
      } else if latestAvailability == .cardWithoutIdentity {
        stopManagementRefresh()
        if state != .recovered { state = .reading }
      } else {
        stopManagementRefresh()
        state = .idle
      }
    }

    /// The activation token is inserted only after the extension has
    /// finished its read, so this read no longer races token creation.
    ///
    /// It merely populates the activation form and never changes a PIN.
    private func startManagementRefreshIfNeeded() {
      guard managementRefresh == nil else { return }
      managementRefreshID += 1
      let refreshGeneration = managementRefreshID
      let request = CardRequest()
      let model = management
      managementRefresh = Task { @MainActor [weak self] in
        guard let self, !Task.isCancelled, management === model else { return }
        await CardRequest.$current.withValue(request) { await model.refresh() }
        guard managementRefreshID == refreshGeneration, !Task.isCancelled else { return }
        managementRefresh = nil
      }
    }

    private func stopManagementRefresh() {
      managementRefreshID += 1
      managementRefresh?.cancel()
      managementRefresh = nil
    }

    /// A local read never changes the login model or publishes a token.
    private func recoverStalledCard() async {
      guard state == .reading, !paused, !DemoMode.shared.isActive,
        let local = await LocalCardRecovery.read(using: tokenWatcher),
        !Task.isCancelled, !settled, state == .reading, !paused, !DemoMode.shared.isActive,
        !LoginIdentityModel.shared.isReady
      else { return }
      CardSelection.shared.local = local
      state = .recovered
      local.watchRemoval()
    }

    /// The aggregate presence flag may stay true across a fast swap.
    internal func recoveredCardRemoved(_ local: LocalCardRecovery) {
      guard state == .recovered, CardSelection.shared.local === local else { return }
      state = .idle
      reconcile()
    }

    /// Has the system read the just-activated card again, so its
    /// identity replaces the activation token without the holder
    /// reinserting the card.
    internal func cardActivated(using model: CardManagementModel) {
      guard !DemoMode.shared.isActive, model === management, activations.count == 1,
        let (token, insertion) = activations.first
      else { return }
      Task.detached(priority: .utility) {
        guard await DocumentRegistry.shared.activations[token] == insertion else { return }
        _ = SlotCardReset.resetCard(slotNamed: insertion.slotName)
      }
    }

    internal func stop() {
      stopManagementRefresh()
      state = .idle
    }
  }

#endif
