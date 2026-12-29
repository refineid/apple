// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A change of a pending operation's state the custodian reports (RAPP
/// v26.12.29 §7.1, §8.2).
public enum ProgressEvent: String, Sendable, Equatable, CaseIterable {
  /// The card was found or the wait is over.
  case cardWaitEnded = "card_wait_ended"
  /// The custodian shows the approval or credential prompt (§8.2 item 3).
  case consentShown = "consent_shown"
  /// Another session's operation holds the card (§8.2 item 2).
  case queued = "queued"
  /// The custodian waits for the holder to present the card (§8.2 item 4).
  case waitingForCard = "waiting_for_card"
  /// The device must be unlocked before a credential command can start (§8.2 item 3).
  case waitingForUnlock = "waiting_for_unlock"
}
