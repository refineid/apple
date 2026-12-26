// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  /// A view of the existing phone session that opens no second connection.
  internal struct RemoteCardModel {
    internal enum Row: Equatable {
      case connecting(String)
      case holder(String, PersistentTokenPairing)
      case unnamed
    }

    @MainActor internal static var current: Self {
      let registry = PersistentTokenRegistry.shared
      return Self(
        pairID: registry.pairedPhoneID,
        reader: DocumentRegistry.shared.phone,
        at: Date())
    }

    private let paired: Bool
    internal let identity: IdentityDocument?
    internal let offersSafariSetup: Bool
    internal let pairing: PersistentTokenPairing?

    internal var hasPair: Bool {
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--pretend-paired") { return true }
      #endif
      return paired
    }

    /// Retained identities remain visible during grace but cannot start an operation.
    internal var holder: String? {
      guard let name = identity?.holderLine,
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        return nil
      }
      return name
    }

    internal init(pairID: Data?, reader: RemoteDocumentReader?, at now: Date) {
      paired = pairID != nil
      if let reader, reader.pairing.pairID == pairID, let offered = reader.identity(at: now) {
        pairing = reader.pairing
        identity = offered
        offersSafariSetup = offered.readiness.canAuthenticate && reader.hasEstonianIssuer
      } else {
        pairing = nil
        identity = nil
        offersSafariSetup = false
      }
    }

    /// Only a new pairing shows progress (RAPP v26.12.25 section 4.7).
    internal func row(hasCardRequest: Bool, phoneJustPaired: String?) -> Row {
      if let holder, let pairing {
        return .holder(holder, pairing)
      }
      if !hasCardRequest, let phoneJustPaired {
        return .connecting(phoneJustPaired)
      }
      return .unnamed
    }
  }
#endif
