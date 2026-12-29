// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// User-facing read errors and protocol failure classification for
/// ``TravelDocumentReader``.
extension TravelDocumentReader {
  /// User-facing failure cases for reading a travel document.
  internal enum ReadError: LocalizedError, Sendable {
    /// PACE failed because the entered CAN did not match the chip.
    case accessKeyRejected

    /// The reader reported a card present, but it could not be powered or was mute.
    case cardMute

    /// Communication broke off while reading the chip.
    case communicationInterrupted

    /// The card does not expose eMRTD/PACE on the contact interface; NFC is required.
    case contactlessRequired

    /// No smart card or passport was detected in any attached reader.
    case noCardPresent

    /// The card has no ICAO Doc 9303 eMRTD application (for example EstEID 2025 or an org card).
    case notTravelDocument

    /// Generic protocol or reader failure.
    case readFailed

    /// Localized explanation safe to show to the user.
    internal var errorDescription: String? {
      switch self {
      case .accessKeyRejected:
        String(localized: "Wrong CAN.")

      case .cardMute:
        String(localized: "The card did not respond.")

      case .communicationInterrupted:
        String(localized: "Connection interrupted.")

      case .contactlessRequired:
        String(localized: "Use the contactless (NFC) reader.")

      case .noCardPresent:
        String(localized: "No card or passport on the reader.")

      case .notTravelDocument:
        String(localized: "This card has no travel document data.")

      case .readFailed:
        String(localized: "Could not read travel document data.")
      }
    }
  }

  internal static func classifyError(_ error: any Error, isContactless: Bool) -> ReadError {
    if let readError = error as? ReadError { return readError }
    if let cardError = error as? CardOperationError {
      switch cardError {
      case .travelDocumentNotPresent,
        .selectRejected(.fileNotFound),
        .selectRejected(.conditionsNotSatisfied),
        .selectRejected(.securityNotSatisfied):
        return .notTravelDocument

      case .travelDocumentMismatch:
        return .noCardPresent

      case .exchangeUnanswered, .sessionUnavailable:
        return .communicationInterrupted

      default:
        break
      }
    }
    if let paceFailure = error as? PaceEstablishment.Failure {
      return classifyPace(paceFailure, isContactless: isContactless)
    }
    if let transportError = error as? SmartCardChannel.TransportError,
      transportError == .responseTimedOut
    {
      return .communicationInterrupted
    }
    return .readFailed
  }

  private static func classifyPace(_ paceFailure: PaceEstablishment.Failure, isContactless: Bool)
    -> ReadError
  {
    switch paceFailure {
    case .authenticationTokenMismatch, .cardRejected(.authenticationFailed):
      return .accessKeyRejected

    case .cardAccessUnreadable,
      .noSupportedSuite,
      .cardRejected(.referenceDataNotFound),
      .cardRejected(.fileNotFound),
      .cardRejected(.conditionsNotSatisfied):
      return isContactless ? .notTravelDocument : .contactlessRequired

    case .cardRejected:
      return isContactless ? .readFailed : .contactlessRequired

    default:
      return .readFailed
    }
  }
}
