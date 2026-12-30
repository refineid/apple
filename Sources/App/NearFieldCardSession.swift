// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  import CardCore
  import CryptoTokenKit
  import Foundation

  /// One hold of the card against the phone's own antenna: the system NFC
  /// slot, the live card in it, and the single line of text the holder can
  /// read while the system sheet is up.
  ///
  /// `update(message:)` is the ONLY instruction that reaches the holder
  /// once the sheet is presented -- there is no app UI in front of it --
  /// so every step of a flow built on this type says what it is doing
  /// through it.
  ///
  /// Opening the slot is retried while the system answers "busy" or with
  /// the reader's pause after a field (``NearFieldSlotRequest``). `nfcd`
  /// releases the radio asynchronously after a previous hold, so a second
  /// attempt shortly after a first is normal rather than exceptional; a
  /// Busy answer costs about 2.5 seconds by itself, which is why the
  /// retry budget is counted in attempts and not in a deadline.
  ///
  /// The card is only usable inside its exclusive session: a sessionless
  /// `TKSmartCard.transmit` on the Built-in NFC Slot is parked by `ctkd`
  /// forever -- it neither answers nor fails. This type therefore hands
  /// out no bare card. Card I/O goes through ``withCardSession(sheet:_:)``,
  /// which begins the session before the first APDU.
  ///
  /// Ending is asymmetric on purpose, and ``isMissing`` is what says so.
  /// The app's own hold may end when its work is done, but a session held
  /// across a system-driven mint must be released only when the slot is
  /// genuinely `.missing`: releasing it on any other non-`validCard`
  /// state was measured tearing a signature down part way through a read.
  ///
  /// Provenance: `SafariIdentityPrime.openOneSystemNFCSession`,
  /// `createSystemRegistrationSlot`, `isBusyNFCError` and
  /// `waitForSmartCard` in the donor
  /// `platform/apple/RefineID/Local/SafariIdentityPrime+OneSystemNFC.swift`
  /// and `SafariIdentityPrime+SystemSlot.swift`.
  ///
  /// `@unchecked Sendable` is the deliberate bridge across CryptoTokenKit:
  /// the slot and the card are not `Sendable`, they are stored once at
  /// init and never reassigned. The observer only signals a change. The
  /// waiter alone creates the live card.
  internal final class NearFieldCardSession: @unchecked Sendable {
    /// Why a hold never reached a live card.
    internal enum Failure: Error, Equatable {
      /// The radio was still busy after every retry.
      case antennaBusy

      /// The slot opened but no card ever became valid in it.
      case cardNeverArrived

      /// The holder closed the system sheet before presenting a card.
      case dismissed

      /// `nfcd` has paused reader mode to let the radio cool, and will not
      /// open a slot until the pause lifts on its own.
      case readerCoolingDown

      /// The system would not give this app an NFC slot at all.
      case slotRefused
    }

    /// The card in the slot, reachable only inside its session.
    private let card: TKSmartCard

    /// The slot the card is in, for its state and its answer to reset.
    private let slot: TKSmartCardSlot

    /// The system NFC session, which owns the sheet the holder sees.
    private let presentation: Presentation
    internal var fieldID: UUID { presentation.fieldID }

    /// Installed once before a custodian session is handed to the field owner.
    private var presenceObservation: NSKeyValueObservation?

    internal var originalCardIsPresent: Bool { holdsValidCard && card.isValid }

    /// The card's answer to reset, empty when the slot reports none.
    ///
    /// This is what names the card for the prime store, so a slot that
    /// answers nothing must be refused rather than folded into a shared
    /// identifier.
    internal var answerToReset: Data {
      slot.atr?.bytes ?? Data()
    }

    /// Whether the slot still holds a valid card right now.
    internal var holdsValidCard: Bool {
      slot.state == .validCard
    }

    /// The slot's state right now.
    internal var slotState: TKSmartCardSlot.State {
      slot.state
    }

    /// Whether the slot is empty right now.
    internal var isSlotMissing: Bool {
      slot.state == .missing
    }

    /// Whether the slot is gone for good: the one state that means a held
    /// session is safe to release; any other non-`validCard` state can be
    /// a card that is still there and still answering.
    internal var isMissing: Bool {
      slot.state == .missing
    }

    private init(
      presentation: Presentation,
      slot: TKSmartCardSlot,
      card: TKSmartCard
    ) {
      self.presentation = presentation
      self.slot = slot
      self.card = card
    }

    /// Opens the system NFC slot and waits for a live card in it, the
    /// sheet showing the opening guidance for this operation.
    ///
    /// The returned session owns the sheet until ``end()``.
    internal static func open(showing operation: NearFieldOperation) async throws
      -> NearFieldCardSession
    {
      try await open(message: NearFieldSheet.opening(operation))
    }

    /// Only a live card can trigger the positioning cue.
    internal static func open(message: String) async throws -> NearFieldCardSession {
      guard WebEidCancellation.acquisition?.isCancelled != true else { throw CancellationError() }
      // Set this before opening the slot so the token extension leaves
      // the live channel to the app for the duration of this hold.
      let owner = UUID()
      let marked = CardStateReset.registrationLock.withLock { current in
        let status = PrimeStore.markRegistrationField(owner)
        if status == errSecSuccess { current = owner }
        return status
      }
      if marked == errSecDuplicateItem { throw Failure.antennaBusy }
      guard marked == errSecSuccess else {
        throw CardPriming.storeFailure(marked)
      }
      do {
        guard let manager = TKSmartCardSlotManager.default else {
          #if DEBUG
            HolderTrace.say("NearFieldCardSession.open: TKSmartCardSlotManager.default is nil")
          #endif
          throw Failure.slotRefused
        }
        let opened = try await openSlot(manager: manager, message: message)
        guard let openedName = opened.slotName,
          let openedSlot = manager.slotNamed(openedName)
        else {
          #if DEBUG
            HolderTrace.say(
              "NearFieldCardSession.open: slot '\(opened.slotName ?? "nil")' not found in manager"
            )
          #endif
          opened.end()
          throw Failure.slotRefused
        }
        #if DEBUG
          HolderTrace.say(
            "NearFieldCardSession.open: slot '\(openedName)' opened, waiting for card"
          )
        #endif
        let panel = Presentation(opened, fieldID: owner, opening: message)
        return try await detectCard(
          in: openedSlot, named: openedName, from: manager, panel: panel)
      } catch {
        PrimeStore.clearRegistrationField(matching: owner)
        throw error
      }
    }

    private static func detectCard(
      in openedSlot: TKSmartCardSlot,
      named openedName: String,
      from manager: TKSmartCardSlotManager,
      panel: Presentation
    ) async throws -> NearFieldCardSession {
      do {
        let live = try await Self.waitForCard(in: openedSlot, named: openedName, from: manager)
        #if DEBUG
          let elapsed = TraceTiming.milliseconds(panel.measurement.elapsed)
          ExtensionTrace.record("nfc-app contactMs=" + elapsed)
        #endif
        let result = Self(presentation: panel, slot: openedSlot, card: live)
        try await MainActor.run {
          guard !Task.isCancelled, WebEidCancellation.acquisition?.isCancelled != true else {
            throw Failure.dismissed
          }
          guard !result.isMissing else { throw Failure.dismissed }
          guard result.holdsValidCard, result.card.isValid else { throw Failure.cardNeverArrived }
          CardPrimingFeedback.detected()
        }
        return result
      } catch {
        panel.end()
        throw error
      }
    }

    private static func waitForCard(
      in openedSlot: TKSmartCardSlot,
      named slotName: String,
      from manager: TKSmartCardSlotManager
    ) async throws -> TKSmartCard {
      var live: TKSmartCard?
      let changes = NearFieldArrival()
      let observation = openedSlot.observe(\.state, options: [.initial, .new]) { slot, _ in
        #if DEBUG
          HolderTrace.say("waitForCard: slot state \(slot.state.traceName)")
        #endif
        changes.signal()
      }
      defer { observation.invalidate() }
      let state = await changes.wait {
        if WebEidCancellation.acquisition?.isCancelled == true { return .dismissed }
        guard openedSlot.state != .missing, manager.slotNames.contains(slotName) else {
          return .dismissed
        }
        if openedSlot.state == .validCard, let detected = openedSlot.makeSmartCard() {
          live = detected
          return .detected
        }
        return .waiting
      }
      guard state != .dismissed, !Task.isCancelled,
        WebEidCancellation.acquisition?.isCancelled != true
      else { throw Failure.dismissed }
      guard state == .detected, let live else { throw Failure.cardNeverArrived }
      return live
    }

    internal func observePresenceLoss(_ lost: @escaping @Sendable () -> Void) {
      presenceObservation = slot.observe(\.state, options: [.initial, .new]) {
        [weak self] _, change in
        if change.newValue != .validCard || self?.card.isValid != true { lost() }
      }
    }

    /// Replaces the line of text on the system sheet.
    ///
    /// A refused update is not worth failing a hold over: the card is
    /// still there and the work can still finish, the holder just reads a
    /// staler sentence.
    internal func update(message: String) {
      presentation.update(message)
    }

    /// The meter of `operation` on this hold's sheet, with the card found
    /// and the secure channel running.
    internal func meter(_ operation: NearFieldOperation) -> NearFieldSheet {
      let sheet = NearFieldSheet(operation, answerToReset: answerToReset) { [self] text in
        update(message: text)
      }
      sheet.found()
      return sheet
    }

    /// Ends the hold and dismisses the system sheet.
    internal func end() {
      presentation.end()
    }

    /// Runs `body` inside the card's exclusive session, near-field budget.
    internal func withCardSession<Value>(
      sheet: NearFieldSheet,
      _ body: (SmartCardChannel) throws -> Value
    ) throws -> Value {
      try withCardSession(waits: .nearField, sheet: sheet, body)
    }

    /// Runs `body` inside the card's exclusive session with an explicit wait budget.
    internal func withCardSession<Value>(
      waits: SmartCardChannel.ResponseWait,
      sheet: NearFieldSheet?,
      _ body: (SmartCardChannel) throws -> Value
    ) throws -> Value {
      let channel = makeChannel(waits: waits)
      guard let sheet else { return try channel.withSession(body) }
      return try sheet.tracking { try channel.withSession(body) }
    }

    /// The card's exclusive session, open until its owner ends it.
    internal func openCardSession() throws -> SmartCardChannel.OpenSession {
      try openCardSession(waits: .nearField)
    }

    internal func openCardSession(
      waits: SmartCardChannel.ResponseWait
    ) throws -> SmartCardChannel.OpenSession {
      try makeChannel(waits: waits).openSession()
    }

    private func makeChannel(waits: SmartCardChannel.ResponseWait) -> SmartCardChannel {
      #if DEBUG
        SmartCardChannel(nearField: card, waits: waits, received: presentation.measurement.received)
      #else
        SmartCardChannel(nearField: card, waits: waits, received: nil)
      #endif
    }

    deinit {
      end()
    }
  }

#endif
