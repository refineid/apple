// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Combine
import CryptoTokenKit
import SwiftUI

/// Whether a smart card is physically in a reader right now.
///
/// Slot state is the reader's answer, read without opening any
/// session - no card I/O, nothing held, nothing another process
/// could be made to wait for. It is a different fact from the
/// token's publication: a present card can lack its token, which
/// is exactly the state the login row has to name. What this fact
/// gates is the offering of card work at all - signing a document
/// and managing PINs are not meaningful without a card under them.
@MainActor
internal final class CardPresence: ObservableObject {
  #if FEATURE_CONTACTLESS
    private struct ContactlessInventory: Equatable {
      var slotNames: Set<String> = []
      var passportSlotNames: Set<String> = []
    }
  #endif

  #if os(macOS) && FEATURE_CONTACTLESS
    /// A physical lift captured before the main actor recounts reader slots.
    internal struct ReaderLift: Sendable {
      internal let slotName: String
      internal let observed: ContinuousClock.Instant
    }
  #endif

  internal static let shared = CardPresence()

  #if os(macOS) && FEATURE_CONTACTLESS
    private let liftEvents = PassthroughSubject<ReaderLift, Never>()

    internal var readerLifts: AnyPublisher<ReaderLift, Never> {
      liftEvents.eraseToAnyPublisher()
    }
  #endif

  /// Whether any slot reports a card, responsive or not.
  @Published internal private(set) var isCardPresent = false

  /// Monotonic counter incremented each time a card enters a reader slot,
  /// allowing background observers to detect fast card swaps reliably.
  @Published internal private(set) var readerCardInsertionGeneration: UInt64 = 0

  /// Whether a card is present in an external reader rather than the
  /// iPhone's temporary NFC slot.
  @Published internal private(set) var isReaderCardPresent = false {
    didSet {
      if isReaderCardPresent, !oldValue {
        readerCardInsertionGeneration &+= 1
      }
      #if REFINEID_REMOTE_CARD
        RemoteUseAvailability.readerCardChanged(present: isReaderCardPresent)
      #endif
    }
  }

  /// Whether an external smart card reader hardware is connected.
  @Published internal private(set) var isReaderConnected = false

  /// Whether an external-reader card has completed system probing and
  /// is ready for a session.
  ///
  /// Presence becomes true earlier, while the slot is still `.probing`;
  /// card I/O must wait for this separate fact.
  @Published internal private(set) var isReaderCardReady = false

  /// Names of external-reader slots that currently hold a card, sorted for
  /// stable presentation.
  @Published internal private(set) var occupiedReaderSlotNames: [String] = []

  #if os(macOS) && !FEATURE_CONTACTLESS
    /// Whether a reader sees its card only through its contactless
    /// interface, in a build that cannot read one.
    ///
    /// The Mac reads cards through their contacts. A dual-interface reader
    /// can see a card inserted in the contact slot through its antenna, and
    /// the row asks for the card in the slot instead of waiting for a token
    /// that cannot come. A valid contact slot clears this: the card is then
    /// being read the way the Mac reads cards.
    @Published internal private(set) var isReaderCardOnlyOnAntenna = false
  #endif

  /// Whether the first live slot inventory has replaced presentation
  /// hints supplied by the view that opened card management.
  @Published internal private(set) var hasCompletedInitialScan = false

  #if FEATURE_CONTACTLESS
    /// Whether any of those cards is on a contactless interface.
    ///
    /// Read from the slot's synthesized answer to reset, so it costs
    /// no card I/O and is known the moment the card lands on the
    /// antenna. Only this certainty makes the access-number entry
    /// appear: a contact card never needs one.
    internal var isContactlessCardPresent: Bool { !contactlessInventory.slotNames.isEmpty }

    /// Whether an ICAO Doc 9303 biometric passport is currently present.
    internal var isTravelDocumentPresent: Bool { !contactlessInventory.passportSlotNames.isEmpty }

    @Published private var contactlessInventory = ContactlessInventory()
  #endif

  /// The slots being watched, by name.
  private var slots: [String: TKSmartCardSlot] = [:]

  /// The reader-list observation, alive for the app's lifetime.
  private var namesObservation: NSKeyValueObservation?

  /// Per-slot state observations, keyed like `slots`.
  private var stateObservations: [String: NSKeyValueObservation] = [:]

  /// What waits for the first live slot inventory.
  private let initialScan = InitialScanGate()

  private init() {
    guard let manager = TKSmartCardSlotManager.default else {
      hasCompletedInitialScan = true
      initialScan.complete()
      return
    }
    namesObservation = manager.observe(\.slotNames, options: [.initial]) {
      [weak self] _, _ in
      Task { @MainActor [weak self] in
        self?.watchSlots()
      }
    }
  }

  /// Follows the reader list: watch every slot, forget the gone.
  private func watchSlots() {
    guard let manager = TKSmartCardSlotManager.default else { return }
    let names = Set(manager.slotNames)
    slots = slots.filter { names.contains($0.key) }
    stateObservations = stateObservations.filter { names.contains($0.key) }
    for name in names where slots[name] == nil {
      guard let slot = manager.slotNamed(name) else { continue }
      watch(slot, named: name)
    }
    recount()
    if !hasCompletedInitialScan {
      hasCompletedInitialScan = true
      #if os(iOS) && REFINEID_LOCAL_CARD
        HolderCardServing.availabilityChanged()
      #endif
      #if os(macOS) && REFINEID_REMOTE_CARD
        if isReaderCardPresent {
          PersistentTokenRegistry.shared.readerCardPresenceChanged(isReaderCardPresent: true)
        }
      #endif
      initialScan.complete()
    }
  }

  /// Runs `action` once the first live slot inventory has said whether a
  /// card is in a reader, at once when it has, or after `limit` without it;
  /// a card seen later is reported as any other.
  internal func afterInitialScan(
    atMost limit: Duration, _ action: @escaping @MainActor () -> Void
  ) {
    initialScan.wait(atMost: limit, action)
  }

  /// Watches one slot's card state.
  private func watch(_ slot: TKSmartCardSlot, named name: String) {
    slots[name] = slot
    stateObservations[name] = slot.observe(\.state, options: [.initial, .new]) {
      [weak self] observed, change in
      #if os(macOS) && FEATURE_CONTACTLESS
        let lift = change.newValue == .empty ? ReaderLift(slotName: name, observed: .now) : nil
        let source = ObjectIdentifier(observed)
      #endif
      Task { @MainActor [weak self] in
        self?.recount()
        #if os(macOS) && FEATURE_CONTACTLESS
          if let lift, let self, let current = slots[name], ObjectIdentifier(current) == source {
            liftEvents.send(lift)
          }
        #endif
      }
    }
    recount()
  }

  /// A watcher event may reach the main actor before the slot KVO callback.
  internal func reconcileReaderInsertions() {
    DocumentRegistry.shared.observe(
      slots.map { ReaderSlotObservation(name: $0.key, slot: $0.value) }, slots: slots)
  }

  /// A card is present when any slot says anything but "empty".
  ///
  /// A mute card counts: it is physically there, and "insert your
  /// card" would be the wrong thing to tell its holder.
  private func recount() {
    // Assigned only when it differs. A published property
    // notifies on every write, unchanged or not, and each
    // notification re-renders the window that reads this.
    let observations = slots.map { name, slot in
      ReaderSlotObservation(name: name, slot: slot)
    }
    DocumentRegistry.shared.observe(observations, slots: slots)
    let occupied = observations.filter(\.isCardPresent)
    let occupiedReaderSlots = occupied.filter { slot in
      CardTransport.transport(forSlotNamed: slot.name) == .reader
    }
    let present = !occupied.isEmpty
    let readerPresent = syncOccupiedReaderSlots(from: occupiedReaderSlots)
    let readerReady = occupiedReaderSlots.contains { $0.state == .validCard }
    #if os(macOS) && !FEATURE_CONTACTLESS
      syncReaderAntennaPresence(from: occupiedReaderSlots)
    #endif
    // The reader's attachment is settled before a departing card is
    // reported, so a reader unplugged with its card in it reaches the
    // requester as one word: no card, no reader.
    let readerAttachmentChanged = recountReaderAttachment()
    if present != isCardPresent {
      isCardPresent = present
    }
    #if FEATURE_CONTACTLESS
      syncContactlessPresence(from: occupied)
    #endif
    if readerPresent != isReaderCardPresent {
      isReaderCardPresent = readerPresent
      #if os(iOS) && REFINEID_LOCAL_CARD
        if readerPresent {
          ReaderTokenPublication.shared.readerCardArrived()
        } else {
          ReaderTokenPublication.shared.readerCardDeparted()
        }
        HolderCardServing.availabilityChanged()
      #endif
      #if os(macOS) && REFINEID_REMOTE_CARD
        PersistentTokenRegistry.shared.readerCardPresenceChanged(isReaderCardPresent: readerPresent)
      #endif
    }
    if readerReady != isReaderCardReady {
      isReaderCardReady = readerReady
    }
    #if os(iOS) && REFINEID_LOCAL_CARD
      if readerAttachmentChanged {
        HolderCardServing.readerAttachmentChanged()
      }
    #endif
  }

  #if os(macOS) && !FEATURE_CONTACTLESS
    /// Follows whether a reader sees its card only through its antenna in
    /// a build that cannot read a contactless card.
    ///
    /// A valid contact slot clears the state: the card is then being read
    /// the way the Mac reads cards. A probing contact slot keeps the row
    /// reading rather than asking for a card that may already be seated.
    private func syncReaderAntennaPresence(from readerSlots: [ReaderSlotObservation]) {
      let hasContactCard = readerSlots.contains { slot in
        slot.state == .validCard && slot.interface == .contact
      }
      let hasAntennaCard = readerSlots.contains { slot in
        slot.state == .validCard && slot.interface == .contactless
      }
      let isProbing = readerSlots.contains { $0.state == .probing }
      let onlyAntenna = hasAntennaCard && !hasContactCard && !isProbing
      if onlyAntenna != isReaderCardOnlyOnAntenna {
        isReaderCardOnlyOnAntenna = onlyAntenna
      }
    }
  #endif

  #if FEATURE_CONTACTLESS
    /// Follows whether any occupied slot is a contactless interface,
    /// read from the slot's synthesized answer to reset.
    private func syncContactlessPresence(from occupied: [ReaderSlotObservation]) {
      let inventory = ContactlessInventory(
        slotNames: Set(occupied.filter { $0.interface == .contactless }.map(\.name)),
        passportSlotNames: Set(occupied.filter { $0.cardModel == .finnishPassport }.map(\.name))
      )
      if inventory != contactlessInventory {
        contactlessInventory = inventory
      }
    }
  #endif

  /// Follows whether a contact reader is connected; true when that
  /// changed.
  private func recountReaderAttachment() -> Bool {
    let connected = slots.keys.contains { name in
      CardTransport.transport(forSlotNamed: name) == .reader
    }
    guard connected != isReaderConnected else { return false }
    isReaderConnected = connected
    return true
  }

  /// Updates ``occupiedReaderSlotNames`` and returns whether any reader slot
  /// holds a card.
  private func syncOccupiedReaderSlots(from occupied: [ReaderSlotObservation]) -> Bool {
    let readerSlotNames = occupied.map(\.name).sorted()
    if readerSlotNames != occupiedReaderSlotNames {
      occupiedReaderSlotNames = readerSlotNames
    }
    return !readerSlotNames.isEmpty
  }

  #if DEBUG && REFINEID_REMOTE_CARD
    internal func setReaderCardPresentForTesting(_ present: Bool) {
      isReaderCardPresent = present
      PersistentTokenRegistry.shared.readerCardPresenceChanged(isReaderCardPresent: present)
    }
  #endif
}
