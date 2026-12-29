// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RefineIDTestHost

/// Setup shows a single percentage while other operations include a marker per step.
@Suite
internal struct NearFieldMeterTests {
  /// What a sheet drew, in order.
  private final class Drawing: @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String] = []

    var lines: [String] {
      lock.withLock { texts }
    }

    func draw(_ text: String) {
      lock.withLock { texts.append(text) }
    }
  }

  private static let failureSentence = "the card left"

  /// Seconds left in a security delay the countdown shows.
  private static let countdownSeconds = 30

  /// Longer than one countdown tick.
  private static let pastOneTick: Duration = .milliseconds(1_500)

  /// The row of `markers`, drawn as the meter draws it.
  private static func row(_ markers: [String]) -> String {
    markers.joined(separator: NearFieldMeter.markerGap)
  }

  /// The whole message for `markers` and `operation`.
  private static func message(
    _ markers: [String], _ operation: NearFieldOperation, count: String
  ) -> String {
    operation.title + "\n\n" + Self.row(markers) + "  " + count
  }

  private static func activeStatus(_ operation: NearFieldOperation) -> String {
    switch operation {
    case .setup, .identity, .cardStatus:
      NearFieldMeter.detected
    case .activation, .authentication, .signature, .changePin1, .changePin2, .resetPin1, .resetPin2:
      operation.title
    }
  }

  private static func completion(_ percent: Int) -> String {
    String(localized: "\(NearFieldMeter.count(percent)) complete")
  }

  @Test("Setup identifies the document only after contact and uses a single counter")
  internal func openingMeter() {
    let opening = NearFieldSheet.opening(.setup)
    #expect(opening == String(localized: "Reading") + "\n\n" + Self.completion(0))
    let citizen = NearFieldOperation.identity.title
    let office = String(localized: "Reading organization card")
    for (answer, title) in [
      (CardAnswers.thalesV51Contactless, citizen), (CardAnswers.gemaltoV42, citizen),
      (CardAnswers.estonianV8Contactless, citizen), (CardAnswers.estonianXContactless, citizen),
      (CardAnswers.cosmoXContactless, office), (CardAnswers.idMeContactless, office),
    ] {
      let drawing = Drawing()
      let sheet = NearFieldSheet(.setup, answerToReset: answer) { drawing.draw($0) }
      sheet.found()
      sheet.finish()
      #expect(drawing.lines == [20, 100].map { title + "\n\n" + Self.completion($0) })
    }
  }

  @Test("No identity progress before discovery or during passport setup")
  internal func passportBypassesTheIdentityMeter() {
    for answer in [
      CardAnswers.passport, CardAnswers.malformedCosmoX, CardAnswers.estonianXAsPrinted, Data(),
    ] {
      let drawing = Drawing()
      let sheet = NearFieldSheet(.setup, answerToReset: answer) { drawing.draw($0) }
      sheet.found()
      #expect(drawing.lines.isEmpty)
      #expect(sheet.current.percentage == 0)
    }
  }

  @Test("Each operation has its steps in the order they happen")
  internal func stepLists() {
    #expect(
      NearFieldOperation.setup.steps == [
        .found, .secureChannel, .certificate, .stored, .registered,
      ])
    for signing in [NearFieldOperation.authentication, .signature] {
      #expect(signing.steps == [.found, .secureChannel, .certificate, .credential, .signature])
    }
    #expect(NearFieldOperation.identity.steps == [.found, .secureChannel, .certificate])
    #expect(NearFieldOperation.cardStatus.steps == [.found, .secureChannel, .certificate])
    for credential in [
      NearFieldOperation.activation, .changePin1, .changePin2, .resetPin1, .resetPin2,
    ] {
      #expect(credential.steps == [.found, .secureChannel, .credential])
    }
  }

  @Test("Every operation opens with the card found and the secure channel, under a one-line name")
  internal func everyOperationOpensTheSameWay() {
    let opening: [NearFieldStep] = [.found, .secureChannel]
    for operation in NearFieldOperation.allCases {
      #expect(Array(operation.steps.prefix(opening.count)) == opening)
      #expect(!operation.title.isEmpty)
      #expect(!operation.title.contains(NearFieldMeter.lineBreak))
    }
  }

  @Test("Every read of the card carries the same name")
  internal func readsShareOneName() {
    #expect(NearFieldOperation.identity.title == NearFieldOperation.setup.title)
    #expect(NearFieldOperation.cardStatus.title == NearFieldOperation.setup.title)
  }

  @Test("Placement, detection and completion are distinct across card operations")
  internal func guidanceTracksTheCard() {
    for operation in NearFieldOperation.allCases where operation != .setup {
      let opening = NearFieldSheet.opening(operation)
      #expect(opening.contains(NearFieldMeter.placement))
      #expect(!opening.contains(NearFieldMeter.detected))
      #expect(opening.contains("  0 %"))
      var meter = NearFieldMeter(operation)
      meter.reach(.secureChannel)
      let progress = "  \(100 / operation.steps.count) %"
      #expect(meter.text == Self.activeStatus(operation) + "\n\n" + meter.markers + progress)
      var failed = meter
      failed.fail(at: nil)
      #expect(failed.text == operation.title + "\n\n" + failed.markers + progress)
      meter.finish()
      #expect(meter.text == operation.title + "\n\n" + meter.markers + "  100 %")
    }
  }

  @Test("Every step fits one status, one blank line and the progress row")
  internal func meterFitsTheSheet() {
    for operation in NearFieldOperation.allCases where operation != .setup {
      var meter = NearFieldMeter(operation)
      for (index, step) in operation.steps.enumerated() {
        meter.reach(step)
        let status = step == .found ? operation.title : Self.activeStatus(operation)
        let row = meter.markers + "  \(100 * index / operation.steps.count) %"
        #expect(meter.text.components(separatedBy: "\n") == [status, "", row])
      }
    }
  }

  @Test("A step reached and every step before it are blue")
  internal func reachFillsTheRow() {
    var meter = NearFieldMeter(.authentication)
    meter.reach(.secureChannel)
    #expect(meter.states == [.done, .running, .waiting, .waiting, .waiting])
    let markers = [
      NearFieldMeter.reached, NearFieldMeter.reached,
      NearFieldMeter.waiting, NearFieldMeter.waiting, NearFieldMeter.waiting,
    ]
    #expect(meter.text == Self.message(markers, .authentication, count: "20 %"))
    meter.advance()
    #expect(meter.states == [.done, .done, .running, .waiting, .waiting])
    meter.reach(.found)
    #expect(meter.states == [.done, .done, .running, .waiting, .waiting])
    meter.reach(.stored)
    #expect(meter.states == [.done, .done, .running, .waiting, .waiting])
  }

  @Test("A finished meter is every ball blue")
  internal func finishFillsEverything() {
    var meter = NearFieldMeter(.changePin1)
    meter.reach(.secureChannel)
    meter.finish()
    #expect(meter.states == [.done, .done, .done])
    #expect(
      meter.markers
        == Self.row(Array(repeating: NearFieldMeter.reached, count: meter.states.count)))
    meter.fail(at: nil)
    #expect(meter.states == [.done, .done, .done])
  }

  @Test("A failure turns its own step red and leaves later steps white")
  internal func failureAtANamedStep() {
    var meter = NearFieldMeter(.signature)
    meter.reach(.credential)
    meter.fail(at: .signature)
    #expect(meter.states == [.done, .done, .done, .done, .failed])
    #expect(
      meter.markers
        == Self.row([
          NearFieldMeter.reached, NearFieldMeter.reached, NearFieldMeter.reached,
          NearFieldMeter.reached, NearFieldMeter.failed,
        ]))
    meter.reach(.signature)
    meter.finish()
    #expect(meter.states == [.done, .done, .done, .done, .failed])
  }

  @Test("A signing operation that breaks at the certificate leaves the PIN white")
  internal func signingBrokenBeforeThePin() {
    for signing in [NearFieldOperation.authentication, .signature] {
      var meter = NearFieldMeter(signing)
      meter.reach(.secureChannel)
      meter.advance()
      meter.fail(at: .certificate)
      #expect(meter.states == [.done, .done, .failed, .waiting, .waiting])
    }
  }

  @Test("A failure at no step, or at a step the operation lacks, breaks the running step")
  internal func failureAtTheRunningStep() {
    var unnamed = NearFieldMeter(.authentication)
    unnamed.reach(.credential)
    unnamed.fail(at: nil)
    #expect(unnamed.states == [.done, .done, .done, .failed, .waiting])

    var foreign = NearFieldMeter(.changePin1)
    foreign.reach(.secureChannel)
    foreign.fail(at: .certificate)
    #expect(foreign.states == [.done, .failed, .waiting])
  }

  @Test("The recovery countdown replaces only the dots and leaves progress unchanged")
  internal func recoveryText() {
    var meter = NearFieldMeter(.setup)
    meter.reach(.secureChannel)
    #expect(
      meter.recoveryText(remainingSeconds: Self.countdownSeconds)
        == String(localized: "Reading") + "\n\n20 %"
        + NearFieldMeter.textGap + "\(Self.countdownSeconds)s")
    #expect(meter.recoveryText(remainingSeconds: .zero) == meter.text)
  }

  @Test("A stopped countdown draws nothing after the next change")
  internal func stoppedCountdownStaysQuiet() async throws {
    let drawing = Drawing()
    let sheet = NearFieldSheet(.setup) { text in drawing.draw(text) }
    sheet.reach(.secureChannel)
    sheet.startRecovery()
    #expect(
      drawing.lines.last
        == sheet.current.recoveryText(remainingSeconds: NearFieldSheet.defaultRecoverySeconds))
    sheet.stopRecovery()
    #expect(drawing.lines.last == sheet.current.text)
    sheet.reach(.certificate)
    try await Task.sleep(for: Self.pastOneTick)
    #expect(drawing.lines.last == sheet.current.text)
  }

  @Test
  internal func cancellingDoesNotClaimSuccessOrBlameTheCard() {
    let drawing = Drawing()
    let sheet = NearFieldSheet(.authentication) { text in drawing.draw(text) }
    sheet.reach(.secureChannel)
    let before = drawing.lines
    sheet.complete(.cancelled)
    #expect(drawing.lines == before)
    #if os(iOS)
      #expect(
        WebEidCardRunner.completion(of: .failure(.userCancelled), operation: .authentication)
          == .cancelled)
    #endif
  }

  @Test("The sheet redraws the meter on every change, and the sentence after a failure")
  internal func sheetDrawsEveryChange() {
    let drawing = Drawing()
    let sheet = NearFieldSheet(.resetPin2) { text in drawing.draw(text) }
    sheet.reach(.secureChannel)
    sheet.channelOpened()
    sheet.fail(at: nil, saying: Self.failureSentence)
    var meter = NearFieldMeter(.resetPin2)
    meter.reach(.secureChannel)
    let found = meter.text
    meter.advance()
    let working = meter.text
    meter.fail(at: nil)
    #expect(drawing.lines == [found, working, meter.text, Self.failureSentence])
    #expect(sheet.current == meter)
  }
}
