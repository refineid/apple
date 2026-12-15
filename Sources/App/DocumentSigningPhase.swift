// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation
import OSLog

/// The step a signature in flight is on.
internal enum DocumentSigningPhase: Equatable, Sendable {
  case archiveTimestamp
  case card
  case checkingCertificate
  case phone
  case preparing
  case readingCard
  case timestamp
  case trustLists
  case updatingTrustLists
  case validation

  /// One short line naming the step.
  internal var note: String {
    switch self {
    case .preparing:
      String(localized: "Preparing document…")

    case .trustLists:
      String(localized: "Checking trusted lists…")

    case .updatingTrustLists:
      String(localized: "Updating trusted lists…")

    case .readingCard:
      String(localized: "Reading the card…")

    case .checkingCertificate:
      String(localized: "Checking signing certificate…")

    case .archiveTimestamp:
      String(localized: "Applying archive timestamp…")

    case .card:
      String(localized: "Signing document…")

    case .phone:
      String(localized: "Continue on your phone.")

    case .timestamp:
      String(localized: "Timestamping…")

    case .validation:
      String(localized: "Fetching validity information…")
    }
  }
}

extension DocumentSigner {
  /// Where the signature in flight reports its steps.
  @TaskLocal internal static var phaseObserver: (@Sendable (DocumentSigningPhase) -> Void)?

  #if DEBUG
    private static let phaseLogger = Logger(
      subsystem: "fi.refineid.ReFineID", category: "signing-phase"
    )
  #endif

  /// Tells the observer, if any, which step has begun.
  internal static func report(_ phase: DocumentSigningPhase) {
    #if DEBUG
      phaseLogger.notice("[DocumentSigner] phase \(String(describing: phase), privacy: .public)")
    #endif
    Self.phaseObserver?(phase)
  }

  #if DEBUG
    /// Marks a point between steps in the debug log.
    internal static func phaseTrace(_ point: String) {
      phaseLogger.notice("[DocumentSigner] \(point, privacy: .public)")
    }
  #endif
}
