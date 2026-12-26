// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The session's operation that ended when the session closed (RAPP
/// v26.12.26 §8.1 item 3).
public enum RappEndedOperation: Equatable, Sendable {
  /// The custodian's card command runs to the card's answer, which is
  /// discarded.
  case cardExchangeContinues(RappOperationIdentifier)
  /// The card was not commanded; the operation is dropped.
  case dropped(RappOperationIdentifier)
}
