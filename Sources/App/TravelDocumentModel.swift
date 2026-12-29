// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Volatile in-memory state driving the Travel Document (`eMRTD`) screen.
///
/// Tracks per-slot state when multiple cards are attached on macOS so each
/// card appears in its own tab without cross-contaminating credentials or
/// biometric data. Clears every slot on ``clearAll()``; nothing held here is
/// persisted to disk, Keychain, or UserDefaults.
@MainActor
internal final class TravelDocumentModel: ObservableObject {
  /// Shared volatile instance used by the macOS status window and standalone
  /// Travel Document window.
  internal static let shared = TravelDocumentModel()

  /// Currently attached reader slots shown as tabs when two or more exist.
  @Published internal private(set) var slots: [TravelTab] = []

  /// Currently selected reader slot name when desktop slots are present.
  @Published internal var selectedSlotName: String? {
    willSet {
      guard newValue != selectedSlotName else { return }
      cancelStoredRead()
    }
  }

  /// Volatile state lasts for one insertion, even when the slot is reused.
  @Published private var statesByDocument: [DocumentID: SlotState] = [:]

  /// Fallback volatile state used when no desktop slot is enumerated (for
  /// example iOS near-field scans).
  @Published private var fallbackState = SlotState()

  /// A named identity requires its own live certificate, even after PACE succeeds.
  internal let expectedCertificate: Data?
  internal let registry: DocumentRegistry

  internal var percentage: Int? { activeState.percentage }

  /// Entered 6-digit Card Access Number for the active card (volatile).
  internal var cardAccessNumber: String {
    get { activeState.cardAccessNumber }
    set { updateState(for: activeSlotName) { $0.cardAccessNumber = newValue } }
  }

  /// Whether a card/NFC read is currently running for the active card.
  internal var isReading: Bool { activeState.isReading }

  internal var media: TravelDocumentMedia { activeState.media }

  /// Most recently read travel document for the active card.
  internal var document: TravelDocumentData? { activeState.document }

  /// Localized error message from the last failed read for the active card.
  internal var failureMessage: String? {
    if slots.isEmpty, registry.insertions.count == 1, let slot = registry.insertions.keys.first {
      return TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: slot, registry: registry
      ).failureMessage
    }
    return activeState.failureMessage
  }

  /// Prevents re-running automatic stored-CAN reads on the same card insertion
  /// when our own post-read `SlotCardReset` toggles `isReaderCardReady`.
  internal var hasAttemptedAutoRead: Bool { activeState.hasAttemptedAutoRead }

  /// The attached slot providing the visible state and receiving reads.
  internal var activeSlotName: String? {
    if let selectedSlotName, slots.contains(where: { $0.slotName == selectedSlotName }) {
      return selectedSlotName
    }
    return slots.first?.slotName
  }

  internal private(set) var lifetime = UUID()
  #if os(iOS) && REFINEID_LOCAL_CARD
    private var cancelBoundRead: (() -> Void)?
  #endif

  private var pendingLookup: UUID?
  private var activeState: SlotState { state(for: activeSlotName) }

  internal convenience init() {
    self.init(expectedCertificate: nil, registry: .shared)
  }

  internal convenience init(expectedCertificate: Data) {
    self.init(expectedCertificate: expectedCertificate, registry: .shared)
  }

  internal init(expectedCertificate: Data?, registry: DocumentRegistry) {
    self.expectedCertificate = expectedCertificate
    self.registry = registry
  }

  /// Keep an automatic attempt bound to the selected insertion across keychain lookup.
  internal func readWithStoredCanIfAvailable() async {
    await readWithStoredCanIfAvailable {
      await Task.detached(priority: .userInitiated) {
        CardCredentialStore.cardAccessNumberCandidates().map(\.number)
      }.value
    }
  }

  internal func readWithStoredCanIfAvailable(
    lookup: () async -> [CardAccessNumber]
  ) async {
    let target = activeSlotName
    let session = lifetime
    let documentID = binding(target)
    let current = state(for: target)
    guard !Task.isCancelled, pendingLookup == nil, current.document == nil,
      !current.isReading, !current.hasAttemptedAutoRead,
      isCurrent(documentID, slotName: target)
    else { return }

    let policy = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: target, registry: registry)
    guard case .allowStoredCan(let permission) = policy else {
      updateState(for: target) { state in
        state.hasAttemptedAutoRead = true
        state.failureMessage = policy.failureMessage
      }
      return
    }

    let lookupID = UUID()
    pendingLookup = lookupID
    let candidates = await lookup()
    guard pendingLookup == lookupID else { return }
    pendingLookup = nil
    guard !Task.isCancelled, session == lifetime, target == activeSlotName,
      permission.isCurrent, isCurrent(documentID, slotName: target), !isReading, document == nil
    else { return }
    guard !candidates.isEmpty else {
      updateState(for: target) { $0.hasAttemptedAutoRead = true }
      return
    }
    let task = beginRead(
      candidates, slot: target, read: Read(payload: .storedDetails(permission)))
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  private func cancelStoredRead() {
    pendingLookup = nil
    let previous = activeState
    guard previous.read?.payload.storedAccess != nil else { return }
    previous.readingTask?.cancel()
    if !previous.hasAttemptedAutoRead {
      updateState(for: activeSlotName) { state in
        state.read = nil
        state.readingTask = nil
      }
    }
  }

  #if os(iOS) && REFINEID_LOCAL_CARD
    /// Setup and remote reads use the same cancellation boundary as the travel view.
    internal func duringBoundRead(
      lifetime: UUID,
      request: TravelDocumentReader.Request,
      read: () async throws -> TravelDocumentReader.ReadResult
    ) async throws -> TravelDocumentReader.ReadResult {
      guard self.lifetime == lifetime, cancelBoundRead == nil else { throw CancellationError() }
      let token = WebEidCancellation.acquisition
      cancelBoundRead = {
        request.cancelled.withLock { $0 = true }
        token?.trip()
      }
      defer { cancelBoundRead = nil }
      do {
        let result = try await read()
        guard self.lifetime == lifetime else { throw CancellationError() }
        return result
      } catch {
        guard self.lifetime == lifetime else { throw CancellationError() }
        throw error
      }
    }
  #endif

  /// Refreshes the list of attached card slots, pruning volatile state for
  /// departed slots and preserving already-read documents for remaining ones.
  internal func refreshSlots(preferredSlotName: String?) {
    let attached = TravelTab.ordered(
      registry.insertions.values.compactMap { insertion in
        TravelTab.from(
          insertion: insertion, printedSerial: registry.printedSerial(for: insertion),
          documentNumber: statesByDocument[insertion.documentID]?.document?.parsedMrz?
            .documentNumber)
      })
    applyAttachedSlots(attached, preferredSlotName: preferredSlotName)
  }

  /// Applies an enumerated slot list synchronously (also used by unit tests).
  internal func applyAttachedSlots(
    _ attached: [TravelTab],
    preferredSlotName: String?
  ) {
    let liveNames = Set(attached.map(\.slotName))
    let liveDocuments = Set(attached.map(\.documentID))
    for (bindingID, state) in statesByDocument where !liveDocuments.contains(bindingID) {
      state.readingTask?.cancel()
    }
    statesByDocument = statesByDocument.filter { liveDocuments.contains($0.key) }
    if let current = selectedSlotName, let previous = binding(current),
      !liveDocuments.contains(previous)
    {
      selectedSlotName = nil
    }
    slots = attached
    if let current = selectedSlotName, liveNames.contains(current) {
      return
    }
    if let preferred = preferredSlotName, liveNames.contains(preferred) {
      selectedSlotName = preferred
      return
    }
    selectedSlotName =
      attached.first(where: \.supportsCanTravelDocument)?.slotName
      ?? attached.first?.slotName
  }

  /// Clears all travel-document data and entered access credentials across
  /// every slot from memory.
  internal func clearAll() {
    lifetime = UUID()
    pendingLookup = nil
    #if os(iOS) && REFINEID_LOCAL_CARD
      cancelBoundRead?()
    #endif
    fallbackState.readingTask?.cancel()
    for state in statesByDocument.values { state.readingTask?.cancel() }
    statesByDocument.removeAll()
    fallbackState = SlotState()
    slots = []
    selectedSlotName = nil
  }

  internal func recordSuccess(
    _ result: TravelDocumentReader.ReadResult,
    access: CardAccessNumber,
    fallbackSlot: String?,
    antenna: DocumentRegistry.Antenna?
  ) {
    let slotName = result.source.slotName ?? fallbackSlot
    if slotName == nil, fallbackState.document != nil { clearAll() }
    let capturedDocument = result.document
    updateState(for: slotName) { state in
      state.document = capturedDocument
      state.terminal = result.terminal
      state.antenna = antenna
      state.access = DocumentAccess(number: access, storedAccess: result.storedAccess)
      state.media = TravelDocumentMedia(document: capturedDocument)
      state.cardAccessNumber = ""
      state.failureMessage = nil
      state.read = nil
      state.readingTask = nil
      state.hasAttemptedAutoRead = true
    }
    #if os(macOS)
      if slotName != nil { refreshSlots(preferredSlotName: slotName) }
    #endif
  }

  internal func binding(_ slotName: String?) -> DocumentID? {
    slots.first { $0.slotName == slotName }?.documentID
  }

  /// Never substitute NFC for a stale selection or an insertion still being resolved.
  internal func hasLocalTarget(in bindings: [String: DocumentID], nearField: Bool) -> Bool {
    if slots.isEmpty { return nearField && bindings.isEmpty }
    guard let name = activeSlotName, let identifier = binding(name) else { return false }
    return bindings[name] == identifier
  }

  internal func isCurrent(_ document: DocumentID?, slotName: String?) -> Bool {
    guard let slotName else { return slots.isEmpty && document == nil }
    guard let document else { return false }
    return binding(slotName) == document && registry.bindings[slotName] == document
  }

  internal func state(for slotName: String?) -> SlotState {
    if let boundID = binding(slotName) {
      return statesByDocument[boundID] ?? SlotState()
    }
    return fallbackState
  }

  internal func updateState(for slotName: String?, _ mutate: (inout SlotState) -> Void) {
    if let boundID = binding(slotName) {
      var entry = statesByDocument[boundID] ?? SlotState()
      mutate(&entry)
      statesByDocument[boundID] = entry
    } else {
      mutate(&fallbackState)
    }
  }
}
