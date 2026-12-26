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
  /// Per-slot volatile read state.
  private struct SlotState {
    var cardAccessNumber = ""
    var isReading = false
    var document: TravelDocumentData?
    var failureMessage: String?
    var hasAttemptedAutoRead = false
  }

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

  /// Entered 6-digit Card Access Number for the active card (volatile).
  internal var cardAccessNumber: String {
    get { activeState.cardAccessNumber }
    set { updateState(for: activeSlotName) { $0.cardAccessNumber = newValue } }
  }

  /// Whether a card/NFC read is currently running for the active card.
  internal var isReading: Bool { activeState.isReading }

  /// Most recently read travel document for the active card.
  internal var document: TravelDocumentData? { activeState.document }

  /// Localized error message from the last failed read for the active card.
  internal var failureMessage: String? { activeState.failureMessage }

  /// Prevents re-running automatic stored-CAN reads on the same card insertion
  /// when our own post-read `SlotCardReset` toggles `isReaderCardReady`.
  internal var hasAttemptedAutoRead: Bool { activeState.hasAttemptedAutoRead }

  /// True when six CAN digits are entered and no read is active on this slot.
  internal var canRead: Bool {
    !isReading && CardAccessNumber(digits: cardAccessNumber) != nil
  }

  /// The attached slot providing the visible state and receiving reads.
  internal var activeSlotName: String? {
    if let selectedSlotName, slots.contains(where: { $0.slotName == selectedSlotName }) {
      return selectedSlotName
    }
    return slots.first?.slotName
  }

  internal private(set) var lifetime = UUID()

  private var activeState: SlotState { state(for: activeSlotName) }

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
  internal func read() {
    guard let can = CardAccessNumber(digits: cardAccessNumber) else { return }
    read(access: can)
  }

  /// Use the explicit reader selection even if other documents are attached.
  internal func read(access can: CardAccessNumber) {
    guard !isReading else { return }
    let targetSlot = activeSlotName
    let session = lifetime
    let documentID = binding(targetSlot)
    updateState(for: targetSlot) { state in
      state.isReading = true
      state.failureMessage = nil
    }

    Task { [weak self] in
      guard let self, session == lifetime, isCurrent(documentID, slotName: targetSlot) else {
        return
      }
      do {
        let result = try await TravelDocumentReader.read(
          accessNumber: can, slotName: targetSlot, documentID: documentID)
        guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
        recordSuccess(result, fallbackSlot: targetSlot)
      } catch {
        guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
        updateState(for: targetSlot) { state in
          state.document = nil
          state.failureMessage = error.localizedDescription
          state.isReading = false
        }
      }
    }
  }

  /// Displays a travel document already read from the status window.
  internal func present(_ result: TravelDocumentReader.ReadResult) -> Bool {
    guard case .readerSlot(let name, let binding) = result.source,
      DocumentRegistry.shared.bindings[name] == binding
    else { return false }
    refreshSlots(preferredSlotName: name)
    selectedSlotName = name
    recordSuccess(result, fallbackSlot: name)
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
    statesByDocument.removeAll()
    fallbackState = SlotState()
    slots = []
    selectedSlotName = nil
  }

  private func readWithStoredCanIfAvailable(
    candidates: [CardAccessNumber],
    slotName targetSlot: String?
  ) async {
    let session = lifetime
    let documentID = binding(targetSlot)
    let current = state(for: targetSlot)
    guard current.document == nil, !current.isReading, !current.hasAttemptedAutoRead else { return }
    updateState(for: targetSlot) { $0.hasAttemptedAutoRead = true }
    guard !candidates.isEmpty else { return }

    updateState(for: targetSlot) { state in
      state.isReading = true
      state.failureMessage = nil
    }
    for number in candidates {
      guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
      do {
        let result = try await TravelDocumentReader.read(
          accessNumber: number, slotName: targetSlot, documentID: documentID)
        guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
        recordSuccess(result, fallbackSlot: targetSlot)
        return
      } catch TravelDocumentReader.ReadError.accessKeyRejected {
        continue
      } catch TravelDocumentReader.ReadError.noCardPresent {
        guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
        updateState(for: targetSlot) { $0.isReading = false }
        return
      } catch {
        guard session == lifetime, isCurrent(documentID, slotName: targetSlot) else { return }
        updateState(for: targetSlot) { state in
          state.failureMessage = error.localizedDescription
          state.isReading = false
        }
        return
      }
    }
    finishAutoRead(session: session, documentID: documentID, slotName: targetSlot)
  }

  private func finishAutoRead(session: UUID, documentID: DocumentID?, slotName: String?) {
    guard session == lifetime, isCurrent(documentID, slotName: slotName) else { return }
    updateState(for: slotName) { $0.isReading = false }
  }

  private func recordSuccess(_ result: TravelDocumentReader.ReadResult, fallbackSlot: String?) {
    let slotName = result.source.slotName ?? fallbackSlot
    let capturedDocument = result.document
    updateState(for: slotName) { state in
      state.document = capturedDocument
      state.cardAccessNumber = ""
      state.failureMessage = nil
      state.isReading = false
      state.hasAttemptedAutoRead = true
    }
    updateTabTitleIfNeeded(for: slotName, document: capturedDocument)
  }

  private func updateTabTitleIfNeeded(for slotName: String?, document: TravelDocumentData) {
    guard
      let slotName,
      let documentNumber = document.parsedMrz?.documentNumber,
      !documentNumber.isEmpty,
      let index = slots.firstIndex(where: { $0.slotName == slotName }),
      slots[index].title != documentNumber,
      !DocumentRegistry.shared.hasPrintedSerial(slotName)
    else {
      return
    }
    let existing = slots[index]
    slots[index] = TravelTab(
      documentID: existing.documentID, slotName: existing.slotName,
      title: documentNumber,
      isContactless: existing.isContactless,
      supportsCanTravelDocument: existing.supportsCanTravelDocument
    )
  }

  private func binding(_ slotName: String?) -> DocumentID? {
    slots.first { $0.slotName == slotName }?.documentID
  }

  private func isCurrent(_ document: DocumentID?, slotName: String?) -> Bool {
    guard let slotName else { return slots.isEmpty && document == nil }
    guard let document else { return false }
    return binding(slotName) == document && DocumentRegistry.shared.bindings[slotName] == document
  }

  private func state(for slotName: String?) -> SlotState {
    if let boundID = binding(slotName) {
      return statesByDocument[boundID] ?? SlotState()
    }
    return fallbackState
  }

  private func updateState(for slotName: String?, _ mutate: (inout SlotState) -> Void) {
    if let boundID = binding(slotName) {
      var entry = statesByDocument[boundID] ?? SlotState()
      mutate(&entry)
      statesByDocument[boundID] = entry
    } else {
      mutate(&fallbackState)
    }
  }
}
