// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Session-only presentation of one complete, side-effect-free retry probe.
///
/// No counter is persisted. Card management publishes reports it already
/// needed; reader insertion may also start one narrow, cancellable counter
/// probe. There is no polling, and identity presentation never waits for it.
@MainActor
internal final class CredentialRetryHealth: ObservableObject {
  private enum RetryThreshold {
    static let lowAttempts: UInt8 = RetryCount.lowAttemptCeiling
    static let zeroAttempts: UInt8 = 0
  }

  // MARK: Nested Types

  /// The only useful destination while the key is critical.
  ///
  /// Both PINs blocked take one form that resets them with one PUK
  /// entry; otherwise PIN 1 wins when both PINs need recovery. A PUK at
  /// one or two tries removes every operation because both reset
  /// commands spend that counter. A PUK at no tries left removes
  /// nothing: the reset goes to the card, which answers for itself.
  internal enum Recovery: Equatable {
    case resetPin1
    case resetPin2
    case resetBothPins
    case useOtherSoftware
  }

  // MARK: Static Properties

  internal static let shared = CredentialRetryHealth()

  // MARK: Properties

  @Published internal private(set) var readerProbeFailed = false
  @Published internal private(set) var level: PinStatus.Severity?
  @Published internal private(set) var recovery: Recovery?

  /// The accepted report behind the level, so the management screen
  /// can name the exact counters the color came from.
  @Published internal private(set) var report: CredentialProbeReport?

  /// Whether the card enforces changing its initial PIN 2 before signing
  /// is allowed (EstEID 2025, GED24035 sections 3.1 and 8.3.4).
  @Published internal private(set) var pin2RequiresChangeBeforeSigning = false

  /// Whether the card now in the reader is an Estonian eID card.
  @Published internal private(set) var isEstonianCard = false

  /// Whether the PIN codes window has opened by itself for the card now
  /// in the reader; it opens once per insertion, so a window the holder
  /// closed stays closed through later readings of the same card.
  internal var openedForCard = false {
    didSet { owner?.opened = openedForCard }
  }

  private var owner: LocalRetryState?

  private var readerRefresh: Task<Void, Never>?
  private var refreshGeneration = 0

  // MARK: Static Functions

  /// The destination for one accepted set of counters, or nil while no
  /// PIN counter is at or below the low-attempt ceiling.
  internal static func recovery(pin1: UInt8, pin2: UInt8, puk: UInt8) -> Recovery? {
    if puk != RetryThreshold.zeroAttempts, puk <= RetryThreshold.lowAttempts {
      return .useOtherSoftware
    }
    if pin1 == RetryThreshold.zeroAttempts, pin2 == RetryThreshold.zeroAttempts {
      return .resetBothPins
    }
    if pin1 <= RetryThreshold.lowAttempts {
      return .resetPin1
    }
    if pin2 <= RetryThreshold.lowAttempts {
      return .resetPin2
    }
    return nil
  }

  // MARK: Functions

  internal func beginDemo() {
    select(nil)
    openedForCard = false
  }

  internal func endDemo() {
    clear()
    #if os(macOS)
      CardSelection.shared.synchronizeHealth()
    #endif
  }

  /// Changes the projection without forgetting another insertion's reading.
  internal func select(_ next: LocalRetryState?) {
    guard owner !== next else { return }
    cancelReaderRefresh()
    owner = next
    openedForCard = next?.opened ?? false
    apply(next?.report)
  }

  /// Accepts a result only for the original publication.
  internal func receive(_ report: CredentialProbeReport?, from source: LocalRetryState) {
    guard owner === source else { return }
    cancelReaderRefresh()
    source.record(report)
    apply(source.report)
  }

  internal func markChange(from source: LocalRetryState) {
    guard owner === source else { return }
    cancelReaderRefresh()
    source.requireChange()
    apply(source.report)
  }

  /// A completed operation can change counters even after the holder switches cards.
  internal func invalidate(_ source: LocalRetryState) {
    source.record(nil)
    guard owner === source else { return }
    cancelReaderRefresh()
    apply(nil)
  }

  /// A completed batch or browser prompt can leave the same insertion in place.
  internal func reprobeIfSelected(_ source: LocalRetryState?) {
    guard let source, owner === source else { return }
    refreshFromReaderIfNeeded()
  }

  /// Global reader notifications can refer to an unrelated slot.
  internal func clearIfUnbound() {
    if owner == nil { clear() }
  }

  /// Starts a reader retry probe only when no report is loaded and no probe
  /// is already in flight for the current card.
  internal func refreshFromReaderIfNeeded() {
    guard report == nil, readerRefresh == nil else { return }
    refreshFromReader()
  }

  /// Starts one non-blocking retry probe for the newly inserted reader card.
  ///
  /// A replacement or removal invalidates the generation, so a late answer can
  /// never color the key for a card that is no longer present.
  internal func refreshFromReader() {
    #if os(macOS)
      let request = CardRequest()
      guard !DemoMode.shared.isActive, let owner, request.retries === owner else { return }
    #endif
    cancelReaderRefresh()
    apply(nil)
    let generation = refreshGeneration
    readerRefresh = Task { [weak self] in
      #if os(macOS)
        let freshReport = await CardRequest.$current.withValue(request) {
          await CardMaintenance.credentialReport(transport: .reader, cardAccessNumber: nil)
        }
      #else
        let freshReport = await CardMaintenance.credentialReport(
          transport: .reader, cardAccessNumber: nil)
      #endif
      guard
        !Task.isCancelled,
        let self,
        refreshGeneration == generation
      else { return }
      readerRefresh = nil
      #if os(macOS)
        guard request.isCurrent else { return }
        receive(freshReport, from: owner)
        readerProbeFailed = freshReport == nil
      #else
        apply(freshReport)
      #endif
    }
  }

  /// Accepts only a complete and plausible report.
  ///
  /// A locked result is the card's semantic zero; every other non-counter
  /// outcome makes the status unavailable rather than inviting a guess.
  internal func update(_ report: CredentialProbeReport?) {
    select(nil)
    cancelReaderRefresh()
    apply(report)
  }

  internal func clear() {
    cancelReaderRefresh()
    owner?.record(nil)
    openedForCard = false
    recovery = nil
    level = nil
    report = nil
    pin2RequiresChangeBeforeSigning = false
    isEstonianCard = false
  }

  internal func markPin2RequiresChangeBeforeSigning() {
    pin2RequiresChangeBeforeSigning = true
  }

  private func apply(_ report: CredentialProbeReport?) {
    pin2RequiresChangeBeforeSigning =
      owner?.requiresChange ?? report?.pin2RequiresChangeBeforeSigning ?? false
    isEstonianCard = report?.isEstonianCard ?? false
    let status = report.map(PinStatus.init(report:))
    guard let status, let severity = status.severity,
      let pin1 = status.pin1Remaining, let pin2 = status.pin2Remaining,
      let puk = status.pukRemaining
    else {
      recovery = nil
      level = nil
      self.report = nil
      return
    }

    self.report = report
    recovery = Self.recovery(
      pin1: pin1.attemptsRemaining, pin2: pin2.attemptsRemaining, puk: puk.attemptsRemaining)
    level = severity
  }

  private func cancelReaderRefresh() {
    readerProbeFailed = false
    refreshGeneration &+= 1
    readerRefresh?.cancel()
    readerRefresh = nil
  }
}
