// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Errors raised by the hardware test harness.
///
/// Descriptions never include credential digits, candidate lengths, holder
/// names, MRZ strings, or raw personal identifiers.
public enum HarnessError: Error, Equatable, Sendable, CustomStringConvertible {
  /// A credential file could not be read or did not contain a valid code.
  case invalidCredentialFile(role: String)

  /// Command-line arguments could not be parsed.
  case invalidUsage(String)

  /// A required credential file path was omitted.
  case missingCredential(role: String)

  /// Process lacks the `com.apple.security.smartcard` entitlement needed by CryptoTokenKit.
  case missingSmartcardEntitlement

  /// A present card failed to answer power-up reset (`SCARD_STATE_MUTE`).
  case muteCard(readers: [String])

  /// No responsive card matched the requested interface and slot filter.
  case noMatchingCard(interface: HarnessInterface, filter: String?)

  /// No smart-card slot manager or readers were available.
  case noReaders

  /// A card session could not be opened on the selected slot.
  case sessionFailed(String)

  /// A hardware verification step failed.
  case stepFailed(step: String, detail: String)

  /// Zero-secret human-readable error description.
  public var description: String {
    switch self {
    case .invalidCredentialFile(let role):
      "Invalid or unreadable credential file for \(role)"

    case .invalidUsage(let message):
      "Usage error: \(message)"

    case .missingCredential(let role):
      "Missing required credential file for \(role)"

    case .missingSmartcardEntitlement:
      "CryptoTokenKit slot manager unavailable; ad-hoc sign refineid-hw with "
        + "HardwareHarness/smartcard.entitlements"

    case .muteCard(let readers):
      "Card is physically present but mute (did not answer reset): "
        + readers.joined(separator: ", ")

    case .noMatchingCard(let interface, let filter):
      if let filter {
        "No responsive \(interface.rawValue) card matching slot filter '\(filter)'"
      } else {
        "No responsive \(interface.rawValue) card found"
      }

    case .noReaders:
      "No smart-card readers detected"

    case .sessionFailed(let detail):
      "Failed to open smart-card session: \(detail)"

    case .stepFailed(let step, let detail):
      "Step '\(step)' failed: \(detail)"
    }
  }
}
