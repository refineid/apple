// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import AppKit
  import CardCore
  import RappEngine

  /// One explicitly selected passport and peer.
  ///
  /// Neither the listener nor
  /// its current selection is restored when the window opens again.
  @MainActor
  internal final class MacTravelServer: ObservableObject, MacTravelProvider {
    internal struct Passport: Equatable {
      @MainActor internal static var current: Self? {
        let model = TravelDocumentModel.shared
        guard !DemoMode.shared.isActive, !model.isReading, let selected = model.activeSlotName
        else { return nil }
        return Self.selected(selected, in: .shared)
      }

      internal let slot: String
      internal let document: DocumentID

      @MainActor
      internal static func selected(_ selected: String, in registry: DocumentRegistry)
        -> Self?
      {
        guard let bound = registry.bindings[selected],
          registry.insertions[selected]?.observation.cardModel == .finnishPassport
        else { return nil }
        return Self(slot: selected, document: bound)
      }
    }

    internal let disclosure = TravelDisclosure.shared
    internal let queue = CustodianCardQueue<UUID>()
    internal let pairing = RappPairingModel(vault: .travelReader())
    @Published internal private(set) var device: String?
    @Published internal private(set) var failed = false
    private var passport: Passport?
    private weak var window: NSWindow?
    private var listener: StreamSessionListener?
    private var admission = CustodianSessionAdmission()
    private var sessions: [StreamSessionConnection: MacTravelSession] = [:]
    private var generation = UUID()
    private var withdrawing: [UUID: [StreamSessionConnection: RappConnectionCoordinator]] = [:]
    private var rotation: Task<Void, Never>?

    internal var source: TravelDocumentReader.ReadSource? {
      guard let passport, passport == Passport.current,
        NSApp.isActive, window?.occlusionState.contains(.visible) == true
      else { return nil }
      return .readerSlot(passport.slot, passport.document)
    }

    internal var attachment: ReaderAttachment? {
      guard let source else { return nil }
      return DocumentRegistry.shared.travelAttachment(for: source)
    }

    internal var available: Bool {
      guard source != nil, let record = admission.records.first else { return false }
      return (try? pairing.vault.activePairIDs().contains(record.metadata().pairId)) == true
    }

    internal func begin(_ selection: Passport, pairID: Data?) {
      stop()
      passport = selection
      window = NSApp.keyWindow
      guard source != nil else { return }
      if let pairID {
        serve(pairID)
      } else {
        pairing.createOffer()
      }
    }

    internal func serve(_ pairID: Data) {
      guard source != nil, listener == nil,
        let pair = try? RappPairRecord.loadFromVault(pairId: pairID, vault: pairing.vault),
        pair.metadata().role == .proxy, pair.metadata().storageConfirmed
      else {
        stop()
        failed = true
        return
      }
      let record = announcement(pair)
      guard !record.isEmpty else {
        stop()
        failed = true
        return
      }
      device = pair.metadata().peerDisplayName
      admission.records = [pair]
      let delivery = OrderedDelivery(capacity: OrderedDelivery.relayFrameCapacity)
      let active = generation
      let service = StreamSessionListener { [weak self] event in
        let scheduled = delivery.deliver { [weak self] in
          await self?.receive(event, generation: active)
        }
        if !scheduled {
          Task { @MainActor [weak self] in
            if self?.generation == active { self?.stop() }
          }
        }
      }
      listener = service
      service.start(displayName: StreamRendezvousName.ephemeralName(), txtRecord: record)
      rotation = Task { [weak self] in
        let interval = TimeInterval(StreamRendezvousName.hintEpochSeconds)
        while !Task.isCancelled {
          let elapsed = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: interval)
          try? await Task.sleep(for: .seconds(interval - elapsed))
          guard !Task.isCancelled, let self else { return }
          let updated = announcement(pair)
          guard available, !updated.isEmpty else {
            stop()
            return
          }
          service.updateTXTRecord(updated)
        }
      }
    }

    internal func owns(_ candidate: NSWindow) -> Bool { window === candidate }

    internal func stopIfHidden() {
      if passport != nil, source == nil { stop() }
    }

    internal func stop() {
      let retired = generation
      generation = UUID()
      rotation?.cancel()
      rotation = nil
      passport = nil
      window = nil
      device = nil
      failed = false
      pairing.cancel()
      admission = CustodianSessionAdmission()
      let closing = sessions.mapValues(\.coordinator)
      for session in sessions.values { session.stop() }
      sessions.removeAll()
      guard let service = listener else { return }
      listener = nil
      service.stopAccepting()
      withdrawing[retired] = closing
      Task {
        await withTaskGroup(of: Void.self) { group in
          for coordinator in closing.values {
            group.addTask { _ = await coordinator.closeServiceWithdrawn() }
          }
        }
        withdrawing[retired] = nil
        service.cancel()
      }
    }

    internal func read(
      _ request: RappTravelRequest, via transfer: TravelTransfer, access: CardAccessNumber
    ) async throws -> RappTravelResult {
      guard let source else { throw TravelDocumentReader.ReadError.noCardPresent }
      return try await transfer.read(request, source: source, access: access, leaf: nil)
    }

    internal func peerNamed(_ name: RappDisplayName) {
      guard let pairID = admission.records.first?.metadata().pairId else { return }
      device = name.text
      if RappPeerName.record(name, pairID: pairID, in: pairing.vault) { pairing.refresh() }
    }

    internal func revoke(_ pairID: Data) {
      if admission.records.first?.metadata().pairId == pairID { stop() }
      forget(pairID)
    }

    internal func forget(_ pairID: Data) {
      do {
        try RappPairRevocation.revoke(pairID: pairID, in: pairing.vault, clock: RappPlatformClock())
        pairing.refresh()
      } catch {
        failed = true
      }
    }

    private func announcement(_ pair: RappPairRecord) -> [String: String] {
      guard
        let hint = try? pair.discoveryHint(unixTimeSeconds: StreamRendezvousName.unixTime(Date()))
      else { return [:] }
      return StreamRendezvousName.sessionRecord(candidates: [
        RappAnnouncementCandidate(hint: hint, lastUsedMs: pair.metadata().createdAtMs)
      ])
    }

    private func routeClosing(
      _ event: StreamSessionListener.Event,
      to closing: [StreamSessionConnection: RappConnectionCoordinator]
    ) async {
      switch event {
      case .frame(let connection, let frame):
        await closing[connection]?.receive(frame)
      case .closed(let connection, _):
        await closing[connection]?.transportClosed()
      case .ended, .connected:
        break
      }
    }

    private func receive(_ event: StreamSessionListener.Event, generation active: UUID) async {
      if active == generation, source == nil { stop() }
      if let closing = withdrawing[active] {
        await routeClosing(event, to: closing)
        return
      }
      guard active == generation, let listener else { return }
      switch event {
      case .connected:
        break
      case .frame(let connection, let frame):
        if let session = sessions[connection] {
          await session.coordinator.receive(frame)
        } else {
          await admit(frame, on: connection, via: listener)
        }
      case .closed(let connection, _):
        if let session = sessions.removeValue(forKey: connection) {
          session.stop()
          await session.coordinator.transportClosed()
        }
      case .ended:
        stop()
        failed = true
      }
    }

    private func admit(
      _ preamble: Data, on connection: StreamSessionConnection, via service: StreamSessionListener
    ) async {
      guard available,
        case .open(let index) = admission.admit(preamble, transportProfile: rappStreamProfileName())
      else {
        service.disconnect(connection)
        return
      }
      let pair = admission.records[index]
      let frames = RappClosureFrameTransport(
        sender: { [weak service] frame in
          guard let service else { throw StreamRelayTransportError.notConnected }
          try service.send(frame, on: connection)
        }, closer: { [weak service] in service?.disconnect(connection) })
      do {
        let coordinator = try RappConnectionCoordinator(
          role: .proxy, pair: pair, displayName: RappLocalName.displayName, transport: frames,
          maximumLifetimeMilliseconds: RappRequesterPolicy.interactive
            .maximumOperationLifetimeMilliseconds)
        let session = MacTravelSession(
          pairID: pair.metadata().pairId, device: pair.metadata().peerDisplayName,
          server: self, coordinator: coordinator)
        sessions[connection] = session
        await coordinator.start()
        Task { await session.run() }
      } catch {
        service.disconnect(connection)
      }
    }
  }
#endif
