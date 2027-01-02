// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Keeps one operation's ``NearFieldMeter`` and redraws the NFC sheet
/// from it on every change.
///
/// Every step change goes through here, so the sheet always shows the
/// whole meter rather than whichever half was written most recently. The
/// card work runs on its own queue and reports from there, so the meter
/// lives behind a lock.
///
/// Every draw happens under the lock, so a countdown tick cannot land
/// after a later change and leave a stale message on the sheet.
///
/// `@unchecked Sendable` is the audit: the meter, the timer and every
/// draw happen only under the lock, and `draw` is itself safe to call
/// from any thread.
internal final class NearFieldSheet: @unchecked Sendable {
  /// Cancellation dismisses the sheet without inventing a failed step.
  internal enum Completion: Equatable, Sendable {
    case cancelled
    case failed(NearFieldStep?)
    case succeeded
  }

  /// Estimated length of a card's anti-tamper delay, in seconds.
  internal static let defaultRecoverySeconds: Int = 45

  /// Between two redraws of the recovery countdown.
  private static let recoveryTick: DispatchTimeInterval = .seconds(1)

  /// Replaces the message on the sheet.
  private let draw: @Sendable (String) -> Void

  private let lock = NSLock()
  private var meter: NearFieldMeter
  private var recoveryTimer: DispatchSourceTimer?
  private var recoverySecondsLeft = 0

  /// Which countdown is current; a start or a stop moves it on, so a tick
  /// of an earlier countdown is recognised and dropped.
  private var recoveryGeneration = 0

  /// The meter drawn now.
  internal var current: NearFieldMeter {
    lock.withLock { meter }
  }

  /// A sheet for `operation` that draws through `draw`; nothing is drawn
  /// until the first change.
  internal convenience init(
    _ operation: NearFieldOperation, draw: @escaping @Sendable (String) -> Void
  ) {
    self.init(operation, answerToReset: nil, draw: draw)
  }

  internal init(
    _ operation: NearFieldOperation,
    answerToReset: Data?,
    draw: @escaping @Sendable (String) -> Void
  ) {
    meter = NearFieldMeter(operation, answerToReset: answerToReset)
    self.draw = draw
  }

  /// Keep placement guidance visible regardless of where iOS presents the sheet.
  internal static func opening(_ operation: NearFieldOperation) -> String {
    let status =
      operation == .setup
      ? NearFieldMeter(operation).text
      : operation.title + NearFieldMeter.textGap + NearFieldMeter.count(0)
    return status + NearFieldMeter.lineBreak + NearFieldMeter.placement
  }

  internal func found() {
    change { $0.found() }
  }

  /// Scope updates to this operation's worker, including when a channel stays open.
  internal func tracking<Value>(_ work: () throws -> Value) rethrows -> Value {
    try CardOperationProgress.$observer.withValue(
      { [self] event in
        change { $0.record(event) }
      }, operation: work)
  }

  /// `step` runs now and every step before it is done.
  internal func reach(_ step: NearFieldStep) {
    change { $0.reach(step) }
  }

  /// Channel preparation may have already reported PACE confirmation.
  internal func channelOpened() {
    change { $0.channelOpened() }
  }

  internal func complete(_ completion: Completion) {
    switch completion {
    case .cancelled:
      stopRecovery()
    case .failed(let step):
      fail(at: step)
    case .succeeded:
      finish()
    }
  }

  /// Every step is done.
  internal func finish() {
    change { $0.finish() }
  }

  /// The operation broke at `step`, or at the step running now when
  /// `step` is nil.
  internal func fail(at step: NearFieldStep?) {
    fail(at: step, saying: NearFieldMeter.cardNotRead)
  }

  /// The operation broke at `step`, or at the step running now when
  /// `step` is nil, and `sentence` says why.
  ///
  /// The meter with its broken step is drawn first; the sentence then
  /// replaces it, because the panel truncates anything past its line and
  /// a meter and a reason together cost the reason.
  internal func fail(at step: NearFieldStep?, saying sentence: String) {
    lock.withLock {
      let previous = meter
      meter.fail(at: step)
      guard previous != meter else { return }
      recoveryTimer?.cancel()
      recoveryTimer = nil
      recoveryGeneration += 1
      recoverySecondsLeft = 0
      draw(meter.text)
      draw(sentence)
    }
  }

  /// Counts down the estimated length of a card's anti-tamper delay
  /// (FIA_AFL.1/PACE) beside the meter, so the holder keeps the card
  /// still while the card waits it out.
  internal func startRecovery() {
    let estimatedSeconds = Self.defaultRecoverySeconds
    let timer = DispatchSource.makeTimerSource(
      queue: DispatchQueue(label: "fi.refineid.nearfield.recovery"))
    timer.schedule(deadline: .now() + Self.recoveryTick, repeating: Self.recoveryTick)
    let generation: Int? = lock.withLock {
      guard !meter.isTerminal else { return nil }
      recoveryTimer?.cancel()
      recoveryTimer = timer
      recoveryGeneration += 1
      recoverySecondsLeft = estimatedSeconds
      draw(meter.recoveryText(remainingSeconds: estimatedSeconds))
      return recoveryGeneration
    }
    guard let generation else {
      timer.cancel()
      timer.resume()
      return
    }
    timer.setEventHandler { [weak self] in
      self?.tick(of: generation)
    }
    timer.resume()
  }

  /// Stops the recovery countdown.
  internal func stopRecovery() {
    lock.withLock {
      guard let timer = recoveryTimer else { return }
      timer.cancel()
      recoveryTimer = nil
      recoveryGeneration += 1
      recoverySecondsLeft = 0
      draw(meter.text)
    }
  }

  /// One second of the countdown `generation`; a tick already queued
  /// when that countdown stopped or restarted draws nothing.
  private func tick(of generation: Int) {
    lock.withLock {
      guard generation == recoveryGeneration, recoverySecondsLeft > 0 else { return }
      recoverySecondsLeft -= 1
      draw(meter.recoveryText(remainingSeconds: recoverySecondsLeft))
    }
  }

  private func change(_ body: (inout NearFieldMeter) -> Void) {
    lock.withLock {
      let previous = meter
      body(&meter)
      guard previous != meter else { return }
      draw(meter.recoveryText(remainingSeconds: recoveryTimer == nil ? 0 : recoverySecondsLeft))
    }
  }

  deinit {
    recoveryTimer?.cancel()
  }
}
