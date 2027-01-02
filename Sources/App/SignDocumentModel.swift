// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import Foundation
  import Observation

  /// State for signing one document: the file chosen, the PIN2 entry,
  /// and what happened.
  ///
  /// The signed file is offered beside the original, named for its best
  /// signature time, so signing twice never overwrites and the order is
  /// readable from the directory listing.
  @MainActor
  @Observable
  internal final class SignDocumentModel {
    /// The document waiting to be signed.
    internal private(set) var pending: URL?

    /// Everything dropped in one go, in the order it will be signed.
    ///
    /// A day's work arrives together, and signing it one file at a
    /// time means one drop, one panel and one PIN for each.
    internal private(set) var queued: [URL] = []

    /// What became of each document of a batch, as sentences.
    internal private(set) var batchOutcomes: [String] = []

    /// Whether a signature is in flight.
    internal private(set) var working = false

    /// The step the signature in flight is on.
    internal private(set) var phase: DocumentSigningPhase?

    /// Whether a pile is being signed one document after another.
    internal private(set) var signingPile = false

    /// What went wrong, as one user-facing sentence.
    internal private(set) var failure: String?

    /// The failure the holder has yet to acknowledge.
    ///
    /// Held back while a pile is signed, so one alert reports the pile.
    internal var unacknowledgedFailure: String? {
      signingPile ? nil : failure
    }

    /// Resumes the signature waiting on its failure alert.
    @ObservationIgnored internal var acknowledgement: CheckedContinuation<Void, Never>?

    /// Where the last sign action wrote its signed files, in order.
    internal private(set) var signedFiles: [URL] = []

    /// Changes whenever the card leaves, invalidating card work already
    /// awaiting an answer without cancelling work that may still complete.
    @ObservationIgnored internal private(set) var cardAppearance = 0

    /// A non-fatal fact the holder must see beside the signed output.
    internal private(set) var notice: String?

    /// Whether the last sign action produced at least one signature.
    ///
    /// Whether the last action signed a document, so the pile it signed
    /// can be cleared. Reset when an action begins, set as each document
    /// completes.
    internal private(set) var lastActionSignedSomething = false

    /// Only a signature in progress can pause editing.
    internal var canEditQueue: Bool { !working }

    /// Adds documents to the pile, ignoring ones already in it.
    ///
    /// Dropping again piles onto what is there rather than replacing
    /// it, so a stack of documents is built up and signed in one pass.
    /// The newest addition is the one whose options are shown; the
    /// rest are signed with the same choices.
    internal func accept(_ urls: [URL]) {
      let present = Set(queued.map(\.standardizedFileURL))
      let additions = urls.filter { !present.contains($0.standardizedFileURL) }
      queued.append(contentsOf: additions)
      batchOutcomes = []
      guard let focus = additions.first ?? urls.first else { return }
      accept(focus)
    }

    /// Marks the start of one sign action, so acceptance is judged
    /// over the whole action rather than the last document alone.
    internal func beginAction() {
      lastActionSignedSomething = false
      signedFiles = []
      failure = nil
      releaseAcknowledgement()
      notice = nil
    }

    /// Empties the pile once its documents are signed, keeping the
    /// outcome on screen.
    internal func clearQueue() {
      queued = []
      pending = nil
    }

    /// A separate PDF can still need signing after its neighbours were saved.
    internal func removeSavedSources(_ written: Set<URL>) {
      queued.removeAll { written.contains($0) }
      pending = queued.first
    }

    /// Takes one document out of the pile.
    ///
    /// A pile is built by dropping, and a wrong file dropped into it
    /// has to come out again without emptying the pile and starting
    /// over. Removing the document the options are shown for moves
    /// them to the next one, and removing the last leaves the window
    /// as it was before anything was dropped.
    internal func remove(_ url: URL) {
      let target = url.standardizedFileURL
      queued.removeAll { $0.standardizedFileURL == target }
      batchOutcomes = []
      guard !queued.isEmpty else {
        clear()
        return
      }
      if pending?.standardizedFileURL == target {
        pending = queued.first
      }
    }

    /// Points the model at one document of a batch.
    internal func focus(on url: URL) {
      pending = url
    }

    /// Records what became of each document of a batch.
    internal func record(batch outcomes: [String]) {
      batchOutcomes = outcomes
    }

    /// Accepts a dropped or chosen file.
    internal func accept(_ url: URL) {
      if queued.isEmpty {
        queued = [url]
      }
      pending = url
      DocumentSigner.prepareRemoteSigning()
      failure = nil
      releaseAcknowledgement()
      signedFiles = []
      notice = nil
    }

    /// Forgets the pending file and any outcome.
    internal func clear() {
      pending = nil
      queued = []
      batchOutcomes = []
      failure = nil
      releaseAcknowledgement()
      signedFiles = []
      notice = nil
    }

    /// Starts one signing attempt and captures its card appearance.
    ///
    /// Internal, not private: the container signing in
    /// SignDocumentModel+Batch.swift runs the same lifecycle.
    internal func beginSigning() -> Int {
      working = true
      return beginDocument()
    }

    /// Starts the signature of one document within an attempt and
    /// captures its card appearance.
    internal func beginDocument() -> Int {
      phase = .preparing
      failure = nil
      releaseAcknowledgement()
      notice = nil
      return cardAppearance
    }

    /// Ends one signing attempt, whatever became of it.
    internal func endSigning() {
      working = false
      phase = nil
    }

    /// Holds failures back until the whole pile is signed.
    internal func beginPile() {
      signingPile = true
    }

    /// Ends a pile, leaving its one combined failure, if any, to acknowledge.
    internal func endPile(failing message: String?) {
      signingPile = false
      if let message {
        fail(message: message)
      }
    }

    /// Dismisses the failure once the holder has read it.
    internal func acknowledgeFailure() {
      failure = nil
      releaseAcknowledgement()
    }

    /// Acknowledges what the status row says about the last action, one
    /// thing at a time: a failure first, which releases the signature
    /// waiting on it; then the notice and the saved files, shown
    /// together.
    internal func acknowledgeOutcome() {
      if failure != nil {
        acknowledgeFailure()
        return
      }
      notice = nil
      signedFiles = []
    }

    /// Records a completed write.
    internal func complete(with destination: URL) {
      signedFiles.append(destination)
      pending = nil
      lastActionSignedSomething = true
    }

    /// Fails the current signing operation with an error message.
    internal func fail(message: String) {
      failure = message
      notice = nil
    }

    /// Removes outcomes tied to a card that is no longer there.
    ///
    /// The chosen document remains ready for the next insertion.
    internal func cardRemoved() {
      cardAppearance &+= 1
      failure = nil
      releaseAcknowledgement()
    }

    /// Shows the step a signature has reached, while one is in flight.
    internal func show(_ step: DocumentSigningPhase?) {
      guard working else { return }
      phase = step
    }

    /// Sets the informational notice for the current document.
    internal func setNotice(_ value: String?) {
      notice = value
    }
  }

#endif
