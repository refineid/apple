// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  import SwiftUI

  /// What a successful setup hold is allowed to write, and where.
  ///
  /// Gathered into one value because they are one decision: nothing the
  /// holder typed reaches this device until the card has proved the access
  /// number and the identity is registered. No PIN is ever written (RAPP
  /// v26.12.25 §11 item 2).
  @MainActor
  internal struct IdentityCommitments {
    /// Commits the access number once PACE has proved it.
    internal let storeCardAccessNumber: (String) -> Bool

    /// Records that this device now has an identity.
    internal let markRegistered: () -> Void
  }

#endif
