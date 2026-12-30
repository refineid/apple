// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension TravelDocumentModel {
  /// Identifies a verified passport open on one uninterrupted antenna selection.
  internal struct Passport: Equatable, Sendable {
    internal let lifetime: UUID
    internal let securityObject: Data
    internal let antenna: DocumentRegistry.Antenna
  }

  /// Scope both edits and submission to the source that presented the field.
  internal struct AccessTarget: Hashable {
    internal let lifetime: UUID
    internal let slot: String?
    internal let document: DocumentID?
  }

  internal struct Read: Sendable {
    internal let identifier = UUID()
    internal let payload: TravelDocumentReader.Payload
    internal var borrowedFrom: ReaderAttachment.Borrow?
    internal var isAutomatic: Bool {
      if case .storedDetails = payload { return true }
      return false
    }
  }

  /// A later media read must enforce the same authorization as the details read.
  internal struct DocumentAccess {
    internal let antennaNumber: CardAccessNumber?
    internal let reader: ReaderAttachment?
    @MainActor internal var number: CardAccessNumber? { reader?.accessNumber ?? antennaNumber }
    internal let storedAccess: TravelDocumentReader.StoredAccess?

    @MainActor
    internal func image(_ item: TravelDocumentMedia.Item, securityObject: Data) -> Read {
      Read(
        payload: .image(item, securityObject: securityObject, storedAccess: storedAccess),
        borrowedFrom: reader?.borrow)
    }
  }

  /// Only a rejection of a number the holder just supplied calls for correction.
  internal enum Failure: Equatable {
    case incorrectCAN
    case message(String)

    internal var text: String {
      switch self {
      case .incorrectCAN:
        String(localized: "Incorrect CAN.")

      case .message(let text):
        text
      }
    }

    internal static func reader(_ error: TravelDocumentReader.ReadError, entered: Bool) -> Self {
      if entered, error == .accessKeyRejected { return .incorrectCAN }
      return .message(error.localizedDescription)
    }
  }

  /// Per-slot volatile read state.
  internal struct SlotState {
    internal var cardAccessNumber = ""
    internal var read: Read?
    internal var resumeImage: Read?
    internal var isReading: Bool { read != nil }
    internal var media = TravelDocumentMedia(pending: [])
    internal var access: DocumentAccess?
    internal var antenna: DocumentRegistry.Antenna?
    internal var percentage: Int?
    internal var readingTask: Task<Void, Never>?
    internal var document: TravelDocumentData?
    internal var terminal: TravelDocumentProgress?
    internal var failure: Failure?
    internal var hasAttemptedAutoRead = false
  }

  internal var accessTarget: AccessTarget? {
    accessTarget(
      in: registry.bindings, nearField: SupportedCardTransports.offersNearField)
  }

  internal func openPassport(on route: CardSessionRoute) -> Passport? {
    guard case .antenna = route, route.isCurrent(in: registry),
      expectedCertificate == nil, slots.isEmpty, registry.bindings.isEmpty, !isReading,
      let antenna = state(for: nil).antenna, antenna.matches(route),
      let access = state(for: nil).access,
      access.storedAccess == nil, let document, document.parsedMrz?.format == .td3,
      let integrity = document.sodIntegrity, integrity.allMatched,
      integrity.matchedGroups.contains(.dg1), let sod = document.sodBytes, !sod.isEmpty
    else { return nil }
    return Passport(lifetime: lifetime, securityObject: sod, antenna: antenna)
  }

  internal func accessTarget(in bindings: [String: DocumentID], nearField: Bool) -> AccessTarget? {
    guard hasLocalTarget(in: bindings, nearField: nearField) else { return nil }
    return AccessTarget(lifetime: lifetime, slot: activeSlotName, document: binding(activeSlotName))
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
    let slot = activeSlotName
    discardExpiredRetry(for: slot)
    let payload = state(for: slot).resumeImage?.payload ?? .details
    _ = beginRead(can, slot: slot, read: Read(payload: payload))
  }

  /// Reopen details when a reader kept its ID through an unconfirmed reset.
  internal func discardExpiredRetry(for slot: String?) {
    let session = state(for: slot)
    guard let retry = session.resumeImage else { return }
    if retry.payload.storedAccess?.isCurrent == false || session.access?.reader?.isCurrent == false
      || retry.borrowedFrom?.attachment.isCurrent == false
    {
      updateState(for: slot) { $0 = SlotState() }
    }
  }

  internal func load(_ item: TravelDocumentMedia.Item) {
    let state = self.state(for: activeSlotName)
    guard !state.isReading, state.media.pending.contains(item),
      let access = state.access, let sod = state.document?.sodBytes
    else { return }
    let slot = activeSlotName
    let read = access.image(item, securityObject: sod)
    guard let number = access.number else {
      updateState(for: slot) { $0.resumeImage = read }
      return
    }
    _ = beginRead(number, slot: slot, read: read)
  }

  #if os(iOS)
    /// Only a named card being read on the built-in antenna can have a
    /// system scan sheet covering its home view.
    internal func resignIdentity(backgrounded: Bool) {
      if !backgrounded, isReading, slots.isEmpty, expectedCertificate != nil {
        #if DEBUG
          ExtensionTrace.record("travel: retaining foreground scan")
        #endif
        return
      }
      clearAll()
    }

    /// Keep a local setup read only for the lifetime of the travel view.
    internal func presentPassport(
      _ result: TravelDocumentReader.ReadResult,
      access: CardAccessNumber,
      lifetime: UUID,
      antenna: DocumentRegistry.Antenna?
    ) -> Bool {
      guard case .nearField = result.source, result.storedAccess == nil, self.lifetime == lifetime,
        expectedCertificate == nil, !isReading, document == nil, slots.isEmpty,
        registry.bindings.isEmpty, antenna?.isCurrent != false
      else { return false }
      recordSuccess(result, access: access, fallbackSlot: nil, antenna: antenna)
      return true
    }
  #endif

  /// Displays a travel document already read from the status window.
  internal func present(_ result: TravelDocumentReader.ReadResult, access: CardAccessNumber) -> Bool
  {
    guard case .readerSlot(let name, let binding) = result.source,
      registry.bindings[name] == binding, result.storedAccess?.matches(result.source) != false
    else { return false }
    refreshSlots(preferredSlotName: name)
    guard self.binding(name) == binding else { return false }
    selectedSlotName = name
    recordSuccess(result, access: access, fallbackSlot: name, antenna: nil)
    return true
  }

  private func scan(
    _ access: CardAccessNumber, slot: String?, document: DocumentID?, read: Read
  ) async throws -> TravelDocumentReader.ReadResult {
    let session = lifetime
    guard
      let source = readSource(
        slot: slot, document: document, in: registry.bindings,
        nearField: SupportedCardTransports.offersNearField)
    else { throw TravelDocumentReader.ReadError.noCardPresent }
    return try await TravelDocumentReader.read(
      accessNumber: access,
      target: .init(source: source, pairedRoute: nil, borrowedFrom: read.borrowedFrom),
      payload: read.payload, expectedCertificate: expectedCertificate
    ) { [weak self] event in
      Task { @MainActor [weak self] in
        guard let self, lifetime == session, isCurrent(document, slotName: slot),
          state(for: slot).read?.identifier == read.identifier,
          (state(for: slot).percentage ?? -1) < event.percentage
        else { return }
        updateState(for: slot) { $0.percentage = event.percentage }
      }
    }
  }

  internal func beginRead(
    _ number: CardAccessNumber, slot: String?, read: Read
  ) -> Task<Void, Never> {
    let session = lifetime
    let identifier = binding(slot)
    let task = Task { [weak self] in
      guard let self else { return }
      await execute(number, read: read, slot: slot, session: session, document: identifier)
    }
    updateState(for: slot) { state in
      state.read = read
      state.cardAccessNumber = ""
      state.percentage = nil
      state.failure = nil
      state.readingTask = task
    }
    return task
  }

  private func execute(
    _ number: CardAccessNumber,
    read: Read,
    slot: String?,
    session: UUID,
    document identifier: DocumentID?
  ) async {
    defer { finish(read, slot: slot, session: session, document: identifier) }
    @MainActor
    func current() -> Bool {
      !Task.isCancelled && session == lifetime && isCurrent(identifier, slotName: slot)
        && state(for: slot).read?.identifier == read.identifier
        && (read.payload.storedAccess == nil || activeSlotName == slot)
    }
    guard current() else { return }
    do {
      if read.isAutomatic {
        updateState(for: slot) { $0.hasAttemptedAutoRead = true }
      }
      let antenna = slot == nil ? DocumentRegistry.Antenna(in: registry) : nil
      let result = try await scan(number, slot: slot, document: identifier, read: read)
      guard current(), antenna?.isCurrent != false else { return }
      try accept(result, access: number, read: read, slot: slot, antenna: antenna)
    } catch TravelDocumentReader.ReadError.accessKeyRejected where read.isAutomatic {
      // The reader has withdrawn the refused value. Leave a fresh entry field.
      return
    } catch {
      guard current() else { return }
      updateState(for: slot) { state in
        if slot != nil, case .image = read.payload,
          error as? TravelDocumentReader.ReadError == .accessKeyRejected
        {
          state.resumeImage = read
        }
        let failure = error as? TravelDocumentReader.ReadError ?? .readFailed
        state.failure = .reader(failure, entered: slot != nil && read.borrowedFrom == nil)
      }
    }
  }

  private func finish(_ read: Read, slot: String?, session: UUID, document: DocumentID?) {
    guard session == lifetime, isCurrent(document, slotName: slot) else { return }
    updateState(for: slot) { state in
      guard state.read?.identifier == read.identifier else { return }
      state.read = nil
      state.readingTask = nil
    }
  }

  private func accept(
    _ result: TravelDocumentReader.ReadResult,
    access: CardAccessNumber,
    read: Read,
    slot: String?,
    antenna: DocumentRegistry.Antenna?
  ) throws {
    guard case .image(let item, let sod, _) = read.payload else {
      recordSuccess(result, access: access, fallbackSlot: slot, antenna: antenna)
      return
    }
    guard let original = state(for: slot).document, original.sodBytes == sod,
      result.document.sodBytes == sod,
      result.document.mrzString == original.mrzString,
      let image = item.image(in: result.document),
      TravelDocumentImageRenderer.decode(image) != nil
    else { throw TravelDocumentReader.ReadError.readFailed }
    updateState(for: slot) { state in
      state.resumeImage = nil
      state.media.receive(image, for: item)
    }
  }
}
