// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  /// A view of the existing phone session that opens no second connection.
  internal struct RemoteCardModel {
    @MainActor internal static var current: Self {
      let registry = PersistentTokenRegistry.shared
      return Self(
        pairID: registry.pairedPhoneID,
        reader: DocumentRegistry.shared.phone,
        at: Date())
    }

    private let paired: Bool
    internal let identity: IdentityDocument?
    internal let pairing: PersistentTokenPairing?

    internal var hasPair: Bool {
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--pretend-paired") { return true }
      #endif
      return paired
    }

    /// Retained identities remain visible during grace but cannot start an operation.
    internal var holder: String? { identity?.holderLine }

    internal init(pairID: Data?, reader: RemoteDocumentReader?, at now: Date) {
      paired = pairID != nil
      if let reader, reader.pairing.pairID == pairID, let offered = reader.identity(at: now) {
        pairing = reader.pairing
        identity = offered
      } else {
        pairing = nil
        identity = nil
      }
    }
  }
#endif
