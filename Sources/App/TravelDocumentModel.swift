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
  internal var document: TravelDocumentData? {
    activeState.resumeImage == nil ? activeState.document : nil
  }

  /// A different local view or paired read can make access available after entry appears.
  internal var hasReaderAccess: Bool {
    guard let name = activeSlotName, isCurrent(binding(name), slotName: name),
      case .allowStoredCan(let permission) = TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: name, registry: registry)
    else { return false }
    return permission.attachment.accessNumber != nil
  }

  internal var canCorrection: String? {
    guard activeState.failure == .incorrectCAN else { return nil }
    return activeState.failure?.text
  }

  /// Localized error message from the last failed read for the active card.
  internal var failureMessage: String? {
    if slots.isEmpty, registry.insertions.count == 1, let slot = registry.insertions.keys.first {
      return TravelDocumentReader.attachedCardAutoReadPolicy(
        slotName: slot, registry: registry
      ).failureMessage
    }
    return activeState.failure?.text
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

  /// Only the live insertion can reopen a closed presentation.
  internal func readWithStoredCanIfAvailable() async {
    guard !Task.isCancelled, !hasAttemptedAutoRead, let task = startCachedRead() else { return }
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  @discardableResult
  internal func startCachedRead() -> Task<Void, Never>? {
    let target = activeSlotName
    guard document == nil, !isReading, isCurrent(binding(target), slotName: target)
    else { return nil }
    let policy = TravelDocumentReader.attachedCardAutoReadPolicy(
      slotName: target, registry: registry)
    guard case .allowStoredCan(let permission) = policy,
      let number = permission.attachment.accessNumber
    else {
      updateState(for: target) { state in
        state.hasAttemptedAutoRead = true
        state.failure = policy.failureMessage.map(Failure.message)
      }
      return nil
    }
    discardExpiredRetry(for: target)
    let payload: TravelDocumentReader.Payload
    if case .image(let item, let sod, _)? = activeState.resumeImage?.payload {
      payload = .image(item, securityObject: sod, storedAccess: permission)
    } else {
      payload = .storedDetails(permission)
    }
    return beginRead(
      number, slot: target, read: Read(payload: payload, borrowedFrom: permission.attachment.borrow)
    )
  }

  private func cancelStoredRead() {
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
    let authorization = DocumentAccess(
      antennaNumber: slotName == nil ? access : nil,
      reader: registry.travelAttachment(for: result.source), storedAccess: result.storedAccess)
    updateState(for: slotName) { state in
      state.document = capturedDocument
      state.terminal = result.terminal
      state.antenna = antenna
      state.access = authorization
      state.media = TravelDocumentMedia(document: capturedDocument)
      state.cardAccessNumber = ""
      state.failure = nil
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

  /// Use the same insertion check for presenting the CAN field and starting I/O.
  internal func readSource(
    slot: String?, document: DocumentID?, in bindings: [String: DocumentID], nearField: Bool
  ) -> TravelDocumentReader.ReadSource? {
    guard let slot else {
      return nearField && document == nil && slots.isEmpty && bindings.isEmpty ? .nearField : nil
    }
    guard let document, binding(slot) == document, bindings[slot] == document else { return nil }
    return .readerSlot(slot, document)
  }

  internal func hasLocalTarget(in bindings: [String: DocumentID], nearField: Bool) -> Bool {
    readSource(
      slot: activeSlotName, document: binding(activeSlotName), in: bindings, nearField: nearField)
      != nil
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
