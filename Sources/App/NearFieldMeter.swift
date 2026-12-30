// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// The system NFC sheet separates the status from the progress row
/// with one empty line.
///
/// The sheet is where the holder is looking -- the card is against the
/// phone and the app is behind Apple's own panel -- and the panel takes
/// no views: its message is the entire drawing surface, one string. A
/// failure's sentence replaces the message (``NearFieldSheet``).
///
/// The markers are literal glyphs rather than escapes, by a deliberate
/// exception to this repository's ASCII-only source rule: the sheet is a
/// drawing surface made of text, and a table of escapes hides what it
/// actually draws. Each one still names its codepoint.
internal struct NearFieldMeter: Equatable, Sendable {
  /// The first contact can identify a document before any card command.
  internal enum Document: Equatable, Sendable {
    case identity
    case organization
    case passport
    case unknown

    internal var title: String {
      switch self {
      case .identity:
        NearFieldOperation.identity.title
      case .organization:
        String(localized: "Reading organization card")
      case .passport:
        String(localized: "Reading passport")
      case .unknown:
        String(localized: "Reading")
      }
    }

    internal init(_ bytes: Data?) {
      guard let bytes, let answer = AnswerToReset(bytes: bytes) else {
        self = .unknown
        return
      }
      switch FineidCardModel.classify(answerToReset: answer) {
      case .finnishPassport:
        self = .passport
      case .gemaltoMultiAppV4, .thalesMultiAppV5:
        self = .identity
      case .idemiaCosmoX:
        self = .organization
      case nil:
        if answer.indicatesIdMeOrganization {
          self = .organization
        } else {
          self = answer.indicatesEstonian2018 ? .identity : .unknown
        }
      }
    }
  }

  /// U+1F535 LARGE BLUE CIRCLE: a step this hold has reached.
  internal static let reached = "🔵"

  /// U+26AA MEDIUM WHITE CIRCLE: a step not yet reached.
  internal static let waiting = "⚪"

  /// U+1F534 LARGE RED CIRCLE: a step that broke.
  internal static let failed = "🔴"

  /// Space between markers, so the balls read as a row rather than one
  /// blob.
  internal static let markerGap = " "

  /// Space between the count and the markers or security delay.
  internal static let textGap = "  "

  /// Separate the operation name from its guidance.
  internal static let lineBreak = "\n"

  /// Leave one empty line above the progress row.
  private static let markerBreak = "\n\n"

  private static let complete = 100

  /// What the sheet says when an operation for a paired computer ended
  /// without the card's result.
  internal static var cardNotRead: String {
    String(localized: "The card could not be read. Hold it still and try again.")
  }

  internal static var placement: String {
    String(localized: "Hold the card flat against the top of your iPhone's back.")
  }

  internal static var detected: String {
    String(localized: "Card detected. Hold still.")
  }

  internal static var travelOpening: String {
    count(0) + lineBreak + String(localized: "Hold the top of your iPhone against the document.")
  }

  internal static var travelComplete: String {
    documentProgress(String(localized: "Travel document read."), percentage: complete)
  }

  /// The operation drawn.
  internal let operation: NearFieldOperation

  private let document: Document

  /// One state per step of ``operation``, in step order.
  internal private(set) var states: [NearFieldStep.State]

  /// Only a successful result can complete the meter.
  internal private(set) var percentage = 0

  /// The balls alone, one per step.
  internal var markers: String {
    states.map(Self.marker).joined(separator: Self.markerGap)
  }

  /// Keep the operation visible when the card will use a PIN or PUK.
  ///
  /// A second status line can push the markers outside the system sheet.
  internal var text: String {
    if operation == .setup || operation == .authentication {
      return Self.documentProgress(status, percentage: percentage)
    }
    return status + Self.markerBreak + markers + Self.textGap + Self.count(percentage)
  }

  private var status: String {
    if operation == .setup { return document.title }
    guard states.first == .done, states.contains(.running), !hasBroken else {
      return operation.title
    }
    switch operation {
    case .setup, .identity, .cardStatus:
      return Self.detected
    case .activation, .authentication, .signature, .changePin1, .changePin2, .resetPin1, .resetPin2:
      return operation.title
    }
  }

  /// The first step not yet done; nil when every step is.
  private var firstUnfinished: Int? {
    states.firstIndex { $0 != .done }
  }

  /// Whether a step broke.
  private var hasBroken: Bool {
    states.contains(.failed)
  }

  /// A meter with no step reached.
  internal init(_ operation: NearFieldOperation) {
    self.init(operation, answerToReset: nil)
  }

  internal init(_ operation: NearFieldOperation, answerToReset: Data?) {
    document = operation == .setup ? Document(answerToReset) : .unknown
    self.operation = operation
    states = Array(repeating: .waiting, count: operation.steps.count)
  }

  internal static func count(_ percentage: Int) -> String {
    "\(percentage) %"
  }

  /// Travel files have a fixed byte total once all headers have arrived.
  ///
  /// The final bytes still need to pass the document integrity checks.
  internal static func travel(_ status: String, received: Int) -> String {
    documentProgress(status, percentage: min(received, complete - 1))
  }

  private static func documentProgress(_ status: String, percentage: Int) -> String {
    status + markerBreak + String(localized: "\(count(percentage)) complete")
  }

  /// The marker a step's state is drawn as.
  ///
  /// A step being worked on right now counts as reached: the holder is
  /// watching a row fill up, and splitting "started" from "finished"
  /// would add a third colour to answer a question nobody holding a card
  /// is asking.
  private static func marker(_ state: NearFieldStep.State) -> String {
    switch state {
    case .done, .running:
      Self.reached

    case .failed:
      Self.failed

    case .waiting:
      Self.waiting
    }
  }

  /// Only identified cards start the setup meter at first contact.
  internal mutating func found() {
    if operation == .setup, document == .unknown || document == .passport { return }
    reach(.secureChannel)
  }

  /// The delay replaces the dots so the progress row still fits.
  internal func recoveryText(remainingSeconds: Int) -> String {
    guard remainingSeconds > 0 else { return text }
    return status + Self.markerBreak + Self.count(percentage) + Self.textGap
      + "\(remainingSeconds)s"
  }

  /// `step` runs now and every step before it is done.
  ///
  /// A step the operation does not have, one behind the progress already
  /// drawn, or any step once one broke, changes nothing.
  internal mutating func reach(_ step: NearFieldStep) {
    guard let index = operation.steps.firstIndex(of: step), !hasBroken else { return }
    guard index >= firstUnfinished ?? states.count else { return }
    for earlier in states.indices where earlier < index {
      states[earlier] = .done
    }
    states[index] = .running
    percentage = max(percentage, index * Self.complete / states.count)
  }

  /// Confine each fraction to its own step, ignoring repeated or late reports.
  internal mutating func record(_ event: CardOperationProgress) {
    switch event {
    case .pace(let round):
      advance(
        .secureChannel, completed: round.rawValue,
        total: CardOperationProgress.Round.allCases.count)
      if round == .confirmation { channelOpened() }
    case .certificate(let accepted, let total):
      advance(.certificate, completed: accepted, total: total)
    case .verifying:
      reach(.credential)
    case .signing:
      reach(.signature)
    case .recordedSignatures(let completed, let total):
      advance(.signature, completed: completed, total: total)
    }
  }

  private mutating func advance(_ step: NearFieldStep, completed: Int, total: Int) {
    guard let index = firstUnfinished, states[index] == .running,
      operation.steps[index] == step, completed > 0, completed <= total,
      total <= Int.max / Self.complete / states.count
    else { return }
    let fraction = (index * total + completed) * Self.complete / (states.count * total)
    percentage = max(percentage, min(Self.complete - 1, fraction))
  }

  /// A confirmed PACE or a reused channel completes this step exactly once.
  internal mutating func channelOpened() {
    guard let current = firstUnfinished, operation.steps[current] == .secureChannel else { return }
    advance()
  }

  /// The step running now is done and the next one runs.
  internal mutating func advance() {
    guard let current = firstUnfinished, !hasBroken else { return }
    let next = current + 1
    if next < states.count { reach(operation.steps[next]) }
  }

  /// Every step is done.
  internal mutating func finish() {
    guard !hasBroken else { return }
    states = Array(repeating: .done, count: states.count)
    percentage = Self.complete
  }

  /// The operation broke at `step`: every step before it is done and
  /// every step after it waits.
  ///
  /// With no step, or one the operation does not have, the first step
  /// not yet done is the one that broke. A meter already finished or
  /// broken stays as it is.
  internal mutating func fail(at step: NearFieldStep?) {
    guard !hasBroken, let unfinished = firstUnfinished else { return }
    let broken = step.flatMap { operation.steps.firstIndex(of: $0) } ?? unfinished
    for index in states.indices {
      states[index] =
        index < broken ? .done : index == broken ? .failed : .waiting
    }
  }
}
