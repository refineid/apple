// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The phase one operation has reached.
internal enum AuthorizationStage: Equatable {
  /// The custodian takes the PIN: it prompts for one it does not hold, and
  /// entering it is the holder's consent (RAPP v26.12.29 §8.2 item 3); only
  /// an action that needs a PIN comes here.
  case awaitingConsent
  /// The one card command has been handed to the card adapter.
  case executing
  /// A registered read is running.
  case executingSafeRead
  /// Admitted; the reads that precede the PIN have not completed.
  case requested
  /// The result is out.
  case terminal
}
