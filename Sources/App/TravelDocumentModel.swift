// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Volatile in-memory state driving the Travel Document (`eMRTD`) screen.
///
/// Holds parsed MRZ fields and portrait/signature images strictly in memory
/// and clears every field on ``clearAll()``. Nothing held here is persisted
/// to disk, Keychain, or UserDefaults.
@MainActor
internal final class TravelDocumentModel: ObservableObject {
  /// Shared volatile instance used by the macOS status window and standalone
  /// Travel Document window.
  internal static let shared = TravelDocumentModel()

  /// Entered 6-digit Card Access Number (volatile).
  @Published internal var cardAccessNumber = ""

  /// Whether a card/NFC read is currently running.
  @Published internal private(set) var isReading = false

  /// Most recently read travel document, cleared when the window closes.
  @Published internal private(set) var document: TravelDocumentData?

  /// Localized error message from the last failed read, if any.
  @Published internal private(set) var failureMessage: String?

  /// Prevents re-running automatic stored-CAN reads on the same card insertion
  /// when our own post-read `SlotCardReset` toggles `isReaderCardReady`.
  internal private(set) var hasAttemptedAutoRead = false

  /// True when six CAN digits are entered and no read is active.
  internal var canRead: Bool {
    !isReading && CardAccessNumber(digits: cardAccessNumber) != nil
  }

  /// Automatically reads the travel document using any CAN already known to
  /// ``CardCredentialStore`` (for example a FINEID card already open on NFC),
  /// falling back silently to manual CAN entry when no stored CAN matches.
  internal func readWithStoredCanIfAvailable() async {
    guard document == nil, !isReading, !hasAttemptedAutoRead else { return }
    switch await TravelDocumentReader.attachedCardAutoReadPolicy() {
    case .blockedNotTravelDocument:
      hasAttemptedAutoRead = true
      failureMessage = TravelDocumentReader.ReadError.notTravelDocument.errorDescription
      return

    case .requireManualCan:
      hasAttemptedAutoRead = true
      return

    case .allowStoredCan:
      break
    }
    let candidates = await Task.detached(priority: .userInitiated) {
      CardCredentialStore.cardAccessNumberCandidates().map(\.number)
    }.value
    await readWithStoredCanIfAvailable(candidates: candidates)
  }

  /// Tries `candidates` once per card insertion, latching ``hasAttemptedAutoRead``
  /// so a post-read card reset cannot re-enter an infinite read loop.
  internal func readWithStoredCanIfAvailable(candidates: [CardAccessNumber]) async {
    guard document == nil, !isReading, !hasAttemptedAutoRead else { return }
    hasAttemptedAutoRead = true
    guard !candidates.isEmpty else { return }

    isReading = true
    failureMessage = nil
    for number in candidates {
      do {
        let result = try await TravelDocumentReader.read(accessNumber: number)
        document = result.document
        cardAccessNumber = ""
        failureMessage = nil
        isReading = false
        return
      } catch TravelDocumentReader.ReadError.accessKeyRejected {
        continue
      } catch TravelDocumentReader.ReadError.noCardPresent {
        isReading = false
        return
      } catch {
        failureMessage = error.localizedDescription
        isReading = false
        return
      }
    }
    isReading = false
  }

  /// Starts reading the travel document over the active card reader or NFC antenna.
  internal func read() {
    guard !isReading, let can = CardAccessNumber(digits: cardAccessNumber) else { return }
    isReading = true
    failureMessage = nil

    Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await TravelDocumentReader.read(accessNumber: can)
        document = result.document
        cardAccessNumber = ""
        failureMessage = nil
      } catch {
        document = nil
        failureMessage = error.localizedDescription
      }
      isReading = false
    }
  }

  /// Displays a travel document already read from the status window.
  internal func present(_ result: TravelDocumentReader.ReadResult) {
    cardAccessNumber = ""
    document = result.document
    failureMessage = nil
    isReading = false
  }

  /// Clears all travel-document data and entered access credentials from memory.
  internal func clearAll() {
    cardAccessNumber = ""
    document = nil
    failureMessage = nil
    isReading = false
    hasAttemptedAutoRead = false
  }
}
