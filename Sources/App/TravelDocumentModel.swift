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
  @Published internal private(set) var slots: [TravelDocumentSlot] = []

  /// Currently selected reader slot name when desktop slots are present.
  @Published internal var selectedSlotName: String?

  /// Volatile per-slot states keyed by reader slot name.
  @Published private var statesBySlot: [String: SlotState] = [:]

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

  private var activeState: SlotState { state(for: activeSlotName) }

  /// Automatically reads the active card using any CAN already known to
  /// ``CardCredentialStore``, falling back silently to manual CAN entry when
  /// no stored CAN matches.
  internal func readWithStoredCanIfAvailable() async {
    let targetSlot = activeSlotName
    let current = state(for: targetSlot)
    guard current.document == nil, !current.isReading, !current.hasAttemptedAutoRead else { return }
    switch await TravelDocumentReader.attachedCardAutoReadPolicy(slotName: targetSlot) {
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
    let targetSlot = activeSlotName
    let current = state(for: targetSlot)
    guard !current.isReading, let can = CardAccessNumber(digits: current.cardAccessNumber) else {
      return
    }
    updateState(for: targetSlot) { state in
      state.isReading = true
      state.failureMessage = nil
    }

    Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await TravelDocumentReader.read(accessNumber: can, slotName: targetSlot)
        recordSuccess(result, fallbackSlot: targetSlot)
      } catch {
        updateState(for: targetSlot) { state in
          state.document = nil
          state.failureMessage = error.localizedDescription
          state.isReading = false
        }
      }
    }
  }

  /// Displays a travel document already read from the status window.
  internal func present(_ result: TravelDocumentReader.ReadResult) {
    let fallbackSlot = activeSlotName
    if let slotName = result.source.slotName {
      selectedSlotName = slotName
    }
    recordSuccess(result, fallbackSlot: fallbackSlot)
  }

  /// Refreshes the list of attached card slots, pruning volatile state for
  /// departed slots and preserving already-read documents for remaining ones.
  internal func refreshSlots(preferredSlotName: String?) async {
    let serialBySlot = Self.knownPrintedSerialsBySlot()
    let documentNumberBySlot = statesBySlot.compactMapValues { entry in
      entry.document?.parsedMrz?.documentNumber
    }
    let attached = await TravelDocumentReader.attachedSlots(
      printedSerialBySlot: serialBySlot,
      documentNumberBySlot: documentNumberBySlot
    )
    applyAttachedSlots(attached, preferredSlotName: preferredSlotName)
  }

  /// Applies an enumerated slot list synchronously (also used by unit tests).
  internal func applyAttachedSlots(
    _ attached: [TravelDocumentSlot],
    preferredSlotName: String?
  ) {
    let liveNames = Set(attached.map(\.slotName))
    statesBySlot = statesBySlot.filter { liveNames.contains($0.key) }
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
    statesBySlot.removeAll()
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

    updateState(for: targetSlot) { state in
      state.isReading = true
      state.failureMessage = nil
    }
    for number in candidates {
      do {
        let result = try await TravelDocumentReader.read(accessNumber: number, slotName: targetSlot)
        recordSuccess(result, fallbackSlot: targetSlot)
        return
      } catch TravelDocumentReader.ReadError.accessKeyRejected {
        continue
      } catch TravelDocumentReader.ReadError.noCardPresent {
        updateState(for: targetSlot) { $0.isReading = false }
        return
      } catch {
        updateState(for: targetSlot) { state in
          state.failureMessage = error.localizedDescription
          state.isReading = false
        }
        return
      }
    }
    updateState(for: targetSlot) { $0.isReading = false }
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
      Self.knownPrintedSerialsBySlot()[slotName] == nil
    else {
      return
    }
    let existing = slots[index]
    slots[index] = TravelDocumentSlot(
      slotName: existing.slotName,
      title: documentNumber,
      isContactless: existing.isContactless,
      supportsCanTravelDocument: existing.supportsCanTravelDocument
    )
  }

  private func state(for slotName: String?) -> SlotState {
    if let slotName {
      return statesBySlot[slotName] ?? SlotState()
    }
    return fallbackState
  }

  private func updateState(for slotName: String?, _ mutate: (inout SlotState) -> Void) {
    if let slotName {
      var entry = statesBySlot[slotName] ?? SlotState()
      mutate(&entry)
      statesBySlot[slotName] = entry
    } else {
      mutate(&fallbackState)
    }
  }
}
