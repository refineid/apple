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
  @Published internal var selectedSlotName: String?

  /// Volatile state lasts for one insertion, even when the slot is reused.
  @Published private var statesByDocument: [DocumentID: SlotState] = [:]

  /// Fallback volatile state used when no desktop slot is enumerated (for
  /// example iOS near-field scans).
  @Published private var fallbackState = SlotState()

  /// A named identity requires its own live certificate, even after PACE succeeds.
  internal let expectedCertificate: Data?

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
  internal var failureMessage: String? { activeState.failureMessage }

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
    private var cancelSetupRead: (() -> Void)?
  #endif

  private var activeState: SlotState { state(for: activeSlotName) }

  internal init() {
    expectedCertificate = nil
  }

  internal init(expectedCertificate: Data) {
    self.expectedCertificate = expectedCertificate
  }

  /// Automatically reads the active card using any CAN already known to
  /// ``CardCredentialStore``, falling back silently to manual CAN entry when
  /// no stored CAN matches.
  internal func readWithStoredCanIfAvailable() async {
    let targetSlot = activeSlotName
    let session = lifetime
    let documentID = binding(targetSlot)
    let current = state(for: targetSlot)
    guard current.document == nil, !current.isReading, !current.hasAttemptedAutoRead else { return }
    let policy = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: targetSlot, registry: .shared)
    guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
    switch policy {
    case .blockedNotTravelDocument:
      updateState(for: targetSlot) { state in
        state.hasAttemptedAutoRead = true
        state.failureMessage = TravelDocumentReader.ReadError.notTravelDocument.errorDescription
      }
      return

    case .requireManualCan:
      updateState(for: targetSlot) { $0.hasAttemptedAutoRead = true }
      return

    case .allowStoredCan:
      break
    }
    let candidates = await Task.detached(priority: .userInitiated) {
      CardCredentialStore.cardAccessNumberCandidates().map(\.number)
    }.value
    guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
    await readWithStoredCanIfAvailable(candidates: candidates, slotName: targetSlot)
  }

  /// Tries `candidates` once per card insertion on the active slot, latching
  /// ``hasAttemptedAutoRead`` so a post-read card reset cannot re-enter an
  /// infinite read loop.
  internal func readWithStoredCanIfAvailable(candidates: [CardAccessNumber]) async {
    await readWithStoredCanIfAvailable(candidates: candidates, slotName: activeSlotName)
  }

  /// Starts reading the active travel document over its targeted card reader
  /// or iOS NFC antenna.
  internal func read(for target: AccessTarget) {
    guard accessTarget == target, let can = CardAccessNumber(digits: cardAccessNumber) else {
      return
    }
    read(access: can)
  }

  /// Use the explicit reader selection even if other documents are attached.
  internal func read(access can: CardAccessNumber) {
    guard !isReading, document == nil else { return }
    let targetSlot = activeSlotName
    let task = beginRead(
      [can], slot: targetSlot, automatic: false, read: Read(payload: .details))
    updateState(for: targetSlot) { $0.readingTask = task }
  }

  internal func load(_ item: TravelDocumentMedia.Item) {
    let state = activeState
    guard !state.isReading, state.media.pending.contains(item),
      let access = state.access, let sod = state.document?.sodBytes
    else { return }
    let slot = activeSlotName
    let read = Read(payload: .image(item, securityObject: sod))
    let task = beginRead([access], slot: slot, automatic: false, read: read)
    updateState(for: slot) { $0.readingTask = task }
  }

  #if os(iOS) && REFINEID_LOCAL_CARD
    /// The setup sheet owns the radio until the travel view is on screen.
    internal func duringSetupRead(
      lifetime: UUID,
      cancel: @escaping () -> Void,
      read: () async throws -> TravelDocumentReader.ReadResult
    ) async throws -> TravelDocumentReader.ReadResult {
      guard self.lifetime == lifetime, cancelSetupRead == nil else { throw CancellationError() }
      cancelSetupRead = cancel
      defer { cancelSetupRead = nil }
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

  #if os(iOS)
    /// Keep a local setup read only for the lifetime of the travel view.
    internal func presentPassport(
      _ result: TravelDocumentReader.ReadResult, access: CardAccessNumber, lifetime: UUID
    ) -> Bool {
      guard case .nearField = result.source, self.lifetime == lifetime,
        expectedCertificate == nil, !isReading, document == nil, slots.isEmpty,
        DocumentRegistry.shared.bindings.isEmpty
      else { return false }
      recordSuccess(result, access: access, fallbackSlot: nil)
      return true
    }
  #endif

  /// Displays a travel document already read from the status window.
  internal func present(_ result: TravelDocumentReader.ReadResult, access: CardAccessNumber) -> Bool
  {
    guard case .readerSlot(let name, let binding) = result.source,
      DocumentRegistry.shared.bindings[name] == binding
    else { return false }
    refreshSlots(preferredSlotName: name)
    selectedSlotName = name
    recordSuccess(result, access: access, fallbackSlot: name)
    return true
  }

  /// Refreshes the list of attached card slots, pruning volatile state for
  /// departed slots and preserving already-read documents for remaining ones.
  internal func refreshSlots(preferredSlotName: String?) {
    let registry = DocumentRegistry.shared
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
    #if os(iOS) && REFINEID_LOCAL_CARD
      cancelSetupRead?()
    #endif
    fallbackState.readingTask?.cancel()
    for state in statesByDocument.values { state.readingTask?.cancel() }
    statesByDocument.removeAll()
    fallbackState = SlotState()
    slots = []
    selectedSlotName = nil
  }

  private func readWithStoredCanIfAvailable(
    candidates: [CardAccessNumber],
    slotName targetSlot: String?
  ) async {
    let current = state(for: targetSlot)
    guard current.document == nil, !current.isReading, !current.hasAttemptedAutoRead else { return }
    updateState(for: targetSlot) { $0.hasAttemptedAutoRead = true }
    guard !candidates.isEmpty else { return }
    let task = beginRead(
      candidates, slot: targetSlot, automatic: true, read: Read(payload: .details))
    updateState(for: targetSlot) { $0.readingTask = task }
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  internal func recordSuccess(
    _ result: TravelDocumentReader.ReadResult, access: CardAccessNumber, fallbackSlot: String?
  ) {
    let slotName = result.source.slotName ?? fallbackSlot
    let capturedDocument = result.document
    updateState(for: slotName) { state in
      state.document = capturedDocument
      state.access = access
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
    return binding(slotName) == document && DocumentRegistry.shared.bindings[slotName] == document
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
