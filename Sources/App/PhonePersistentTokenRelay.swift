// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import os
  import RappEngine

  #if DEBUG
    /// The event's case name alone, which is what a timeline needs.
    internal func eventCaseName(_ event: RappConnectionCoordinator.Event) -> String {
      String(describing: event).prefix { $0 != "(" }.description
    }
  #endif

  /// Owns the phone side of RAPP: every session the paired computers open,
  /// and the one queue their operations take the card through (RAPP
  /// v26.12.29 §8.2 item 2, §8.3).
  ///
  /// Each routed connection is a session of its own, on the stream
  /// listener or the Bluetooth server; an open session is never a reason to refuse, hold or
  /// displace another (STPA CC-58). The transports are opaque frame
  /// carriers; all identity, sequencing, operation, and fail-stop decisions
  /// belong to RAPP.
  @MainActor
  internal final class PhonePersistentTokenRelay: ObservableObject {
    // MARK: Static Properties

    internal static let shared = PhonePersistentTokenRelay()

    // MARK: Properties

    internal let vault = RappDeviceVault()
    private let policy = RappRequesterPolicy.interactive
    private var pairingsObserver: any NSObjectProtocol?
    /// The sessions open now, by their own identifier.
    internal var sessions: [UUID: ServedSession] = [:]
    /// Hands the card to one operation at a time, across every session.
    internal let cardQueue = CustodianCardQueue<ServedSession.Turn>()
    /// Holds credential actions while the phone is locked, across every
    /// session.
    internal let unlockGate = CustodianUnlockGate<ServedSession.Turn>(
      lockState: ProtectedDataLockState())
    private var unlockObservers: [any NSObjectProtocol] = []
    /// Reject a late read and retire pending offers on every availability change.
    internal var cardEpoch = UUID()
    internal var signingOrigin: SigningOrigin?
    internal var signingLifetime = SigningLifetime()
    internal var previousSigningStatus: RappCardStatus?
    internal var readerPreparation: Task<Void, Never>?
    internal var signingExpiry: Task<Void, Never>?
    internal var refusedSigningLeaf: RappCertificateFingerprint?
    /// What each open session was last told in `card.status`.
    internal var cardReports = CardStatusReports<UUID>()
    /// The session listener, while the phone serves the stream.
    internal var sessionListener: StreamSessionListener?
    /// Takes the listener's events on the main actor, in order.
    internal var sessionListenerEvents: Task<Void, Never>?
    internal var sessionListening = SessionListening()
    /// The GATT server, while the phone serves over Bluetooth.
    internal var bluetoothServer: RappBleGattPeripheral?
    /// Takes the server's events on the main actor, in order.
    internal var bluetoothEvents: Task<Void, Never>?
    /// The pairings and replay memory the server's queue routes links
    /// with, and the pairing each admitted link routed to.
    nonisolated internal let bluetoothRouting = OSAllocatedUnfairLock(
      initialState: BluetoothRouting())
    /// Whether the server advertises now.
    internal var bluetoothAdvertising = false
    /// Takes the pairing links' events while the phone offers a pairing
    /// over Bluetooth.
    internal var bluetoothPairingHandler: ((BluetoothPairingEvent) -> Void)?
    /// Whether the stream listener stays down while the app is in the
    /// background (CC-68).
    internal var streamSuspended = false
    internal var scannerSuspended = false
    /// Observes the app entering and leaving the background.
    internal var lifecycleObservers: [any NSObjectProtocol] = []
    @Published internal var isActivelyConnected = false {
      didSet { connectionIndicator.update(active: isActivelyConnected) }
    }

    /// Whether a paired requester is shown as connected.
    @Published internal private(set) var isPeerConnected = false

    private lazy var connectionIndicator = ConnectionIndicator(
      hold: ConnectionIndicator.defaultHold
    ) {
      [weak self] shown in
      self?.isPeerConnected = shown
    }

    // MARK: Lifecycle

    private init() {
      unlockObservers = ProtectedDataLockState.observeUnlock { [weak self] in
        self?.scannerSuspended = false
        self?.unlockGate.reassess()
        self?.reportCardStatus()
      }
      pairingsObserver = NotificationCenter.default.addObserver(
        forName: RappPairingModel.pairingsDidChangeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.start()
        }
      }
      ReaderTokenPublication.shared.onPublished {
        Task { @MainActor in
          Self.shared.prepareReaderCard()
        }
      }
      observeLifecycle()
    }

    // MARK: Functions

    internal func start() {
      // Remote serving is opt-in: without the holder's choice nothing
      // advertises, so no local-network prompt can surprise them.
      guard RemoteAccessGate.isEnabled else { return }
      // A proxy without an antenna is not a proxy: only near-field
      // devices advertise as the card holder.
      guard SupportedCardTransports.offersNearField else { return }
      guard hasUsablePair() else { return }
      let contexts = PhoneStreamPairContext.resolveAll(vault: vault)
      guard !contexts.isEmpty else { return }
      // Serving again ends a withdrawal still being announced, and serves
      // under a fresh instance name in place of the withdrawn one (RAPP
      // v26.12.29 §4.5).
      if let withdrawal = sessionListening.withdrawal {
        withdrawal.cancel()
        sessionListening.withdrawal = nil
        stopListening()
      }
      startBluetoothServing(contexts)
      guard !streamSuspended else { return }
      startListening(contexts)
    }

    /// Opens the session a routed connection carries, over `pair`.
    ///
    /// `frames` carries the session's frames on `transport`; nil when the
    /// session could not be made, and the caller drops the connection.
    @discardableResult
    internal func openSession(
      pair: RappPairRecord,
      on transport: ServedTransport,
      transportProfile: String,
      frames: RappClosureFrameTransport,
      earlyFrames: [Data]
    ) -> ServedSession? {
      let coordinator: RappConnectionCoordinator
      do {
        coordinator = try RappConnectionCoordinator(
          role: .proxy,
          pair: pair,
          displayName: RappLocalName.displayName,
          transport: frames,
          maximumLifetimeMilliseconds: policy.maximumOperationLifetimeMilliseconds,
          transportProfile: transportProfile)
      } catch {
        #if DEBUG
          DevErrorLog.report("session not started: \(DevErrorLog.reason(error))", source: .app)
        #endif
        return nil
      }
      let session = ServedSession(
        transport: transport, pair: pair.metadata(), coordinator: coordinator,
        cardQueue: cardQueue, unlockGate: unlockGate
      ) { [weak self] session, report in
        self?.sessionReported(session, report)
      }
      sessions[session.identifier] = session
      isActivelyConnected = true
      PairLastUse.markUsed(pairID: session.pairID, at: Date())
      session.start(earlyFrames: earlyFrames)
      return session
    }

    /// The open session on `transport`, if any.
    internal func session(on transport: ServedTransport) -> ServedSession? {
      sessions.values.first { $0.transport == transport }
    }

    /// Acts on what one session reports.
    private func sessionReported(_ session: ServedSession, _ report: ServedSession.Report) {
      switch report {
      case .established:
        // The custodian's first word on a session is which card it holds
        // and whether a reader is connected (§8.4); the requester offers
        // nothing before it.
        cardReports.forget(session.identifier)
        reportCardStatus(to: session)
        prepareReaderCard()

      case .operationOver:
        suspendStreamWhenIdle()

      case .frameOverrun:
        #if DEBUG
          DevErrorLog.report("session dropped: frames outran the delivery queue", source: .app)
        #endif
        dropTransport(of: session)
        session.transportClosed()

      case .closed(let reason):
        sessionClosed(session, reason: reason)
      }
    }

    /// Forgets a session that ended, and the pairing when its close ended
    /// that too.
    private func sessionClosed(
      _ session: ServedSession, reason: RappConnectionCoordinator.CloseReason
    ) {
      #if DEBUG
        if let failure = reason.devErrorName(midOperation: !session.isIdle) {
          let peer = DevErrorLog.peerName(pairID: session.pairID, vault: vault)
          DevErrorLog.report(
            "session closed: \(failure), \(peer), \(session.transport.devErrorName)", source: .app)
        }
      #endif
      guard sessions.removeValue(forKey: session.identifier) != nil else { return }
      cardReports.forget(session.identifier)
      endPairingIfOver(reason, pairID: session.pairID)
      if sessions.isEmpty {
        isActivelyConnected = false
        Task {
          await RappReaderSessionHolder.shared.close()
          await RappNearFieldSessionHolder.shared.closeSession(.lastSessionClosed)
        }
      }
      if !hasUsablePair(), !isOfferingPairingOverBluetooth {
        tearDownTransport()
        return
      }
      suspendStreamWhenIdle()
    }

    /// Ends the connection under `session`: its stream connection or its
    /// Bluetooth link.
    internal func dropTransport(of session: ServedSession) {
      switch session.transport {
      case .stream(let connection):
        sessionListener?.disconnect(connection)

      case .bluetooth(let link):
        bluetoothServer?.close(link)
      }
    }

    /// Destroys the pairing `pairID` when the requester revoked it.
    private func endPairingIfOver(_ reason: RappConnectionCoordinator.CloseReason, pairID: Data) {
      guard reason.peerRevokedPairing else {
        return
      }
      HeldPin1.shared.revoke(pairID: pairID)
      try? RappPairRevocation.revoke(pairID: pairID, in: vault, clock: RappPlatformClock())
      NotificationCenter.default.post(
        name: RappPairingModel.pairingsDidChangeNotification, object: nil)
    }
  }
#endif
