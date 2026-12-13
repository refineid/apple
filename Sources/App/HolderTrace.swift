// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation
import os

/// A stamped line from the card holder, for reading a run back in order.
///
/// The holder's events reach two observers on different queues, so the
/// order two lines appear in says nothing about the order they happened.
/// A stamp does, and it is the only way to tell an answer that arrived
/// too late from one that arrived too early.
///
/// The same rule as ``AppTrace``: Debug and Profile only. TestFlight and
/// Release define no `DEBUG`, so the call compiles to nothing and the
/// `@autoclosure` line is never built.
internal enum HolderTrace {
  // MARK: Static Properties

  #if DEBUG
    private static let logger = Logger(subsystem: "fi.refineid.ReFineID", category: "rapp-holder")
    private static let started = Date()
  #endif

  // MARK: Static Functions

  /// Writes one line, stamped with the seconds since the process began.
  internal static func say(_ line: @autoclosure () -> String) {
    #if DEBUG
      emit(format(elapsed: Date().timeIntervalSince(started), session: nil, line: line()))
    #endif
  }

  /// Writes one session-scoped line, tagged with the process-local session
  /// ordinal (`#1`, `#2`, ...) so traces with multiple paired computers stay
  /// distinguishable without logging any device or pairing identifier.
  internal static func say(session: Int, _ line: @autoclosure () -> String) {
    #if DEBUG
      emit(format(elapsed: Date().timeIntervalSince(started), session: session, line: line()))
    #endif
  }

  #if DEBUG
    internal static func format(elapsed: TimeInterval, session: Int?, line: String) -> String {
      if let session {
        String(format: "[stream-holder %7.3f] #%d %@", elapsed, session, line)
      } else {
        String(format: "[stream-holder %7.3f] %@", elapsed, line)
      }
    }

    private static func emit(_ formatted: String) {
      print(formatted)
      fflush(stdout)
      logger.notice("\(formatted, privacy: .private)")
      AppTrace.append(formatted)
    }
  #endif
}
