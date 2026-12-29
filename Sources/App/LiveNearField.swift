// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import UIKit

  /// The phone's own near field: the system slot CryptoTokenKit gives
  /// the app, the card in it, and the card session with PACE done on it.
  internal final class LiveNearField: NearField {
    /// The slot and its sheet.
    private let session: NearFieldCardSession
    private let fieldID: UUID

    internal var holdsValidCard: Bool {
      let valid = session.originalCardIsPresent
      if !valid { HeldPin1.shared.lostField(fieldID) }
      return valid
    }

    internal var isMissing: Bool {
      session.isMissing
    }

    internal var stateName: String {
      #if DEBUG
        session.slotState.traceName
      #else
        String(session.slotState.rawValue)
      #endif
    }

    private init(session: NearFieldCardSession) {
      self.session = session
      let identifier = UUID()
      fieldID = identifier
      HeldPin1.shared.openedField(identifier)
      session.observePresenceLoss { HeldPin1.shared.lostField(identifier) }
    }

    /// A reused field skips acquisition and its positioning cue.
    internal static func open(message: String) async throws -> LiveNearField {
      let opened = try await NearFieldCardSession.open(message: message)
      return LiveNearField(session: opened)
    }

    /// The operations a fresh channel offers: PACE with the card access
    /// number done and the application selected, or, for an organization
    /// card, the plain channel each operation runs its own PACE on.
    private static func operations(
      over channel: SmartCardChannel,
      opening: NearFieldOpening
    ) -> CardOperations? {
      switch opening {
      case .cardAccessNumber(let digits):
        guard let number = CardAccessNumber(digits: digits) else { return nil }
        let opener = CardMaintenance.CardOpener<Never>.cardAccessNumber(number)
        guard
          case .opened(let operations) = CardMaintenance.openedNearFieldOperations(
            over: channel, kind: .personal, opener: opener)
        else { return nil }
        return operations

      case .organizationCard:
        return CardOperations(channel: channel)
      }
    }

    internal func end() {
      HeldPin1.shared.lostField(fieldID)
      session.end()
    }

    internal func endChannel(_ channel: RappHeldCardChannel) {
      // Replacing a channel can leave the same monitored field open.
      // The presence observer and end() retire that field.
      channel.session.end()
    }

    /// An organization card on its plain channel answers the select with
    /// `6985`, which is the card answering: only a link that gives no
    /// answer fails the keep-alive.
    internal func keepAlive(_ channel: RappHeldCardChannel) async -> Bool {
      await Task.detached(priority: .utility) {
        do {
          try channel.operations.selectCardApplication()
          return true
        } catch  where CardOperationError.refusesBeforePace(error) {
          return true
        } catch {
          return false
        }
      }
      .value
    }

    internal func prepareChannel(_ opening: NearFieldOpening, sheet: NearFieldSheet) async
      -> RappHeldCardChannel?
    {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { [session] in
          guard let open = try? session.openCardSession() else {
            continuation.resume(returning: nil)
            return
          }
          OperationPhaseTrace.mark("slot-session-begun")
          let prepared = sheet.tracking { Self.operations(over: open.channel, opening: opening) }
          guard let operations = prepared else {
            open.end()
            continuation.resume(returning: nil)
            return
          }
          OperationPhaseTrace.mark("pace-done")
          continuation.resume(
            returning: RappHeldCardChannel(session: open, operations: operations))
        }
      }
    }

    internal func show(_ text: String) {
      session.update(message: text)
    }
  }
#endif
