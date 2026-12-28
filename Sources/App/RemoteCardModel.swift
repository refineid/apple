// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  /// A view of the existing phone session that opens no second connection.
  internal struct RemoteCardModel {
    internal enum Row: Equatable {
      case connecting
      case connected
      case replace
      case reopen
      case holder(String, PersistentTokenPairing)
      case unnamed
    }

    internal enum Publication {
      case pending
      case rejected
      case restart
    }

    @MainActor internal static var current: Self {
      let registry = PersistentTokenRegistry.shared
      return Self(
        pairID: registry.pairedPhoneID,
        reader: DocumentRegistry.shared.phone,
        at: Date())
    }

    internal let pairID: Data?
    internal let identity: IdentityDocument?
    internal let offersSafariSetup: Bool
    internal let pairing: PersistentTokenPairing?

    internal var hasPair: Bool {
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--pretend-paired") { return true }
      #endif
      return pairID != nil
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
      self.pairID = pairID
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

    /// A new pairing gets the whole discovery window for its first identity read.
    @MainActor
    internal func connectionWait(justPaired: Data?) -> Duration {
      let reconnectSeconds = 3
      if let pairID, pairID == justPaired { return PersistentTokenRegistry.redialWindow }
      return .seconds(reconnectSeconds)
    }

    /// The session can serve a travel read without publishing a login identity.
    internal func row(
      connectedPairID: Data?, expiredReconnect: Data?, publication: Publication
    ) -> Row {
      if let holder, let pairing {
        return .holder(holder, pairing)
      }
      guard let pairID else { return .unnamed }
      if connectedPairID == pairID {
        if identity != nil || publication == .rejected { return .replace }
        return publication == .restart ? .reopen : .connected
      }
      return identity == nil && expiredReconnect != pairID ? .connecting : .unnamed
    }
  }
#endif
