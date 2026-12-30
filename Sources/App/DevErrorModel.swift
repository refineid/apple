// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import Foundation
  import notify
  import Observation

  /// Recent errors shared by the report, error list and Mac window.
  @MainActor
  @Observable
  internal final class DevErrorModel {
    // MARK: Static Properties

    /// The one model every window shows.
    internal static let shared = DevErrorModel()

    /// The launch argument a screenshot or demonstration run passes to
    /// hide development aids.
    nonisolated internal static let hiddenArgument = "--hide-diagnostics"

    /// Whether this launch shows the display at all.
    nonisolated internal static let isEnabled =
      DevErrorLog.isRecording && !ProcessInfo.processInfo.arguments.contains(hiddenArgument)

    // MARK: Properties

    /// Every recent error, newest first.
    internal private(set) var entries: [DevErrorLog.Entry] = []

    /// Whether the full list is open.
    internal var isListShown = false

    /// Runs once for every error newer than any seen before.
    @ObservationIgnored internal var onArrival: (@MainActor () -> Void)?

    @ObservationIgnored private var newestSeen: UUID?
    @ObservationIgnored private var isObserving = false

    // MARK: Computed Properties

    /// Every error as plain text, one per line and oldest first, as a log
    /// reads.
    internal var transcript: String {
      DevErrorLog.transcript(of: entries.reversed(), timeZone: .current)
    }

    // MARK: Functions

    /// Starts following the log, once per process.
    internal func start() {
      guard Self.isEnabled, !isObserving else { return }
      isObserving = true
      var registration: Int32 = 0
      notify_register_dispatch(DevErrorLog.changedNotification, &registration, .main) {
        [weak self] _ in
        MainActor.assumeIsolated {
          self?.reload()
        }
      }
      reload()
    }

    /// Reads the log again.
    internal func reload() {
      guard Self.isEnabled else { return }
      take(DevErrorLog.read())
    }

    /// Takes the log as stored, oldest first.
    internal func take(_ stored: [DevErrorLog.Entry]) {
      entries = stored.reversed()
      guard let newest = stored.last, newest.identifier != newestSeen else { return }
      newestSeen = newest.identifier
      onArrival?()
    }

    /// Forgets every error, for every process, and closes the list.
    internal func clear() {
      DevErrorLog.clear()
      isListShown = false
      take([])
    }
  }
#endif
