// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension TravelDocumentModel {
  /// Scope both edits and submission to the source that presented the field.
  internal struct AccessTarget: Hashable {
    internal let lifetime: UUID
    internal let slot: String?
    internal let document: DocumentID?
  }

  internal struct Read: Sendable {
    internal let identifier = UUID()
    internal let payload: TravelDocumentReader.Payload
    internal var isAutomatic: Bool { payload.storedAccess != nil }
  }

  /// Per-slot volatile read state.
  internal struct SlotState {
    internal var cardAccessNumber = ""
    internal var read: Read?
    internal var isReading: Bool { read != nil }
    internal var media = TravelDocumentMedia()
    internal var access: CardAccessNumber?
    internal var percentage: Int?
    internal var readingTask: Task<Void, Never>?
    internal var document: TravelDocumentData?
    internal var failureMessage: String?
    internal var hasAttemptedAutoRead = false
  }

  internal var accessTarget: AccessTarget? {
    accessTarget(
      in: DocumentRegistry.shared.bindings, nearField: SupportedCardTransports.offersNearField)
  }

  internal func accessTarget(in bindings: [String: DocumentID], nearField: Bool) -> AccessTarget? {
    guard hasLocalTarget(in: bindings, nearField: nearField) else { return nil }
    return AccessTarget(lifetime: lifetime, slot: activeSlotName, document: binding(activeSlotName))
  }

  private func scan(
    _ access: CardAccessNumber, slot: String?, document: DocumentID?, read: Read
  ) async throws -> TravelDocumentReader.ReadResult {
    let session = lifetime
    let source: TravelDocumentReader.ReadSource
    if let slot, let document {
      source = .readerSlot(slot, document)
    } else {
      #if os(iOS)
        guard slot == nil, document == nil, SupportedCardTransports.offersNearField else {
          throw TravelDocumentReader.ReadError.noCardPresent
        }
        source = .nearField
      #else
        throw TravelDocumentReader.ReadError.noCardPresent
      #endif
    }
    return try await TravelDocumentReader.read(
      accessNumber: access, source: source,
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
    _ candidates: [CardAccessNumber], slot: String?, read: Read
  ) -> Task<Void, Never> {
    let session = lifetime
    let identifier = binding(slot)
    updateState(for: slot) { state in
      state.read = read
      state.percentage = nil
      state.failureMessage = nil
    }
    return Task { [weak self] in
      guard let self else { return }
      defer { finish(read, slot: slot, session: session, document: identifier) }
      @MainActor
      func current() -> Bool {
        !Task.isCancelled && session == lifetime && isCurrent(identifier, slotName: slot)
          && state(for: slot).read?.identifier == read.identifier
          && (!read.isAutomatic || activeSlotName == slot)
      }
      for number in candidates {
        guard current()
        else { return }
        do {
          let result = try await scan(number, slot: slot, document: identifier, read: read)
          guard current()
          else { return }
          try accept(result, access: number, read: read, slot: slot)
          return
        } catch TravelDocumentReader.ReadError.accessKeyRejected
          where read.isAutomatic
        {
          continue
        } catch {
          guard current()
          else { return }
          updateState(for: slot) { $0.failureMessage = error.localizedDescription }
          return
        }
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
    slot: String?
  ) throws {
    guard case .image(let item, let sod) = read.payload else {
      recordSuccess(result, access: access, fallbackSlot: slot)
      return
    }
    guard let original = state(for: slot).document, original.sodBytes == sod,
      result.document.sodBytes == sod,
      result.document.mrzString == original.mrzString,
      let image = item.image(in: result.document),
      TravelDocumentImageRenderer.decode(image) != nil
    else { throw TravelDocumentReader.ReadError.readFailed }
    updateState(for: slot) { $0.media.receive(image, for: item) }
  }
}
