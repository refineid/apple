// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import Foundation

  extension RappNearFieldSessionHolder.Context {
    /// A context over `box`: every question reads the box as it is asked,
    /// and every mark is written before the mark returns.
    internal static func live(
      on box: CredentialSessionBox,
      source: HolderAttention.CardSource,
      permits: @escaping @Sendable () -> Bool
    ) -> Self {
      Self(
        source: source,
        permits: permits,
        isRoleProbed: { role in box.read().probedRoles.contains(role) },
        isNegativePin: { fingerprint in box.read().isNegativePin(fingerprint) },
        markRoleProbed: { role in box.mutate { $0.markProbed(role) } },
        recordNegativePin: { fingerprint, role in
          box.mutate { $0.recordNegativePin(fingerprint, role: role) }
        }
      )
    }

    /// Add the selected registration to the route check at transmission.
    internal func requiring(_ check: @escaping @Sendable () -> Bool) -> Self {
      Self(
        source: source,
        permits: { permits() && check() && permits() },
        isRoleProbed: isRoleProbed, isNegativePin: isNegativePin,
        markRoleProbed: markRoleProbed, recordNegativePin: recordNegativePin)
    }
  }
#endif
