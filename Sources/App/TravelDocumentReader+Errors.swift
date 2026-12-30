// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// User-facing read errors and protocol failure classification for
/// ``TravelDocumentReader``.
extension TravelDocumentReader {
  /// User-facing failure cases for reading a travel document.
  internal enum ReadError: LocalizedError, Sendable, Equatable {
    /// Mutual authentication failed. Discard the access number without assigning blame.
    case accessKeyRejected

    /// The reader reported a card present, but it could not be powered or was mute.
    case cardMute

    /// Communication broke off while reading the chip.
    case communicationInterrupted

    #if REFINEID_LOCAL_CARD && os(iOS)
      case nearField(NearFieldCardSession.Failure)
    #endif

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
        String(localized: "Card authentication failed.")

      case .cardMute:
        String(localized: "The card did not respond.")

      case .communicationInterrupted:
        String(localized: "Connection interrupted.")

      #if REFINEID_LOCAL_CARD && os(iOS)
        case .nearField(let failure):
          CardPriming.summary(for: failure)
      #endif

      case .noCardPresent:
        String(localized: "No card or passport on the reader.")

      case .notTravelDocument:
        String(localized: "This card has no travel document data.")

      case .readFailed:
        String(localized: "Could not read travel document data.")
      }
    }
  }

  internal static func classifyError(_ error: any Error) -> ReadError {
    if let readError = error as? ReadError { return readError }
    if let cardError = error as? CardOperationError {
      switch cardError {
      case .travelDocumentNotPresent:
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
      #if DEBUG
        let cause = openingFailure(paceFailure)
        DevErrorLog.report(cause, source: .app)
        AppTrace.append(cause)
      #endif
      return classifyPace(paceFailure)
    }
    if let transportError = error as? SmartCardChannel.TransportError,
      transportError == .responseTimedOut
    {
      return .communicationInterrupted
    }
    return .readFailed
  }

  #if DEBUG
    /// Never stringify an associated status, credential or retry count.
    private static func openingFailure(_ failure: PaceEstablishment.Failure) -> String {
      switch failure {
      case .cardAccessUnreadable:
        "Travel PACE: access file unreadable"
      case .cardAccessMalformed:
        "Travel PACE: access file malformed"
      case .noSupportedSuite:
        "Travel PACE: unsupported suite"
      case .authenticationTokenMismatch, .cardRejected(.authenticationFailed):
        "Travel PACE: authentication failed"
      case .cardRejected(.conditionsNotSatisfied):
        "Travel PACE: conditions not satisfied"
      case .cardRejected(.referenceDataNotFound):
        "Travel PACE: missing reference"
      case .cardRejected(.wrongLength), .cardRejected(.wrongExpectedLength):
        "Travel PACE: command length refused"
      case .cardRejected(.staleSecureChannel), .cardRejected(.smDataObjectsIncorrect):
        "Travel PACE: stale channel"
      case .cardRejected:
        "Travel PACE: card rejected command"
      default:
        "Travel PACE: opening failed"
      }
    }
  #endif

  /// An opening failure cannot establish which interfaces a document supports.
  private static func classifyPace(_ failure: PaceEstablishment.Failure) -> ReadError {
    switch failure {
    case .authenticationTokenMismatch, .cardRejected(.authenticationFailed):
      return .accessKeyRejected

    case .cardRejected(.staleSecureChannel), .cardRejected(.smDataObjectsIncorrect):
      return .communicationInterrupted

    default:
      return .readFailed
    }
  }
}
