// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// How long a requester keeps offering a certificate the custodian confirmed
/// while no session is open or the custodian reports absence, with no
/// report of the card present in that time (RAPP v26.12.25 §8.4 item 3).
internal enum IdentityOfferGrace {
  /// The grace, in milliseconds.
  internal static let milliseconds: UInt64 = 120_000
}
