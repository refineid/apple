// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// A paired scanner lives only for one uninterrupted source selection.
  ///
  /// Standalone scans require no authentication offer.
  internal struct RemoteTravelScanner: Equatable, Sendable {
    private let source: UUID
    private let route: CardSessionRoute
    private let token: UUID
    private let generation: UInt64
    private let pairID: Data
    private let binding: RappHeldRequesterSession.TravelBinding
    private let identity: RemoteDocumentReader.Selection?

    internal var name: String? {
      identity.flatMap { DistinguishedName.holderLine(fromCertificate: $0.authentication.leafDER) }
    }

    @MainActor internal var isCurrent: Bool {
      let owner = PersistentTokenRegistry.shared
      guard DemoMode.shared.sourceID == source, !DemoMode.shared.isActive,
        route.isCurrent, DocumentRegistry.shared.allowsPhone,
        CardPresence.shared.hasCompletedInitialScan,
        !CardPresence.shared.blocksPhone, PersistentTokenRegistry.followsPhone,
        owner.phoneSelectionGeneration == generation, owner.holderSessionToken == token,
        owner.pairedPhoneID == pairID, Self.currentBinding(in: owner) == binding,
        !owner.sessionSlot.inBackground
      else { return false }
      guard let identity else { return true }
      guard let reader = DocumentRegistry.shared.phone,
        owner.certificatePairID == pairID, owner.holderSession?.cardBinding == identity.binding,
        owner.identityOffer.standing == .confirmed
      else { return false }
      return RemoteDocumentReader.Selection(reader: reader, binding: identity.binding) == identity
    }

    @MainActor private var isSelected: Bool {
      guard isCurrent, PersistentTokenRegistry.pairedPhoneID(in: RappDeviceVault()) == pairID
      else { return false }
      guard let identity else { return true }
      return DocumentRegistry.shared.remoteSelection == identity
    }

    @MainActor
    internal init?(holder: String?) {
      let registry = DocumentRegistry.shared
      let owner = PersistentTokenRegistry.shared
      guard let selected = Self.currentBinding(in: owner),
        !DemoMode.shared.isActive, PersistentTokenRegistry.followsPhone,
        registry.allowsPhone, CardPresence.shared.hasCompletedInitialScan,
        !CardPresence.shared.blocksPhone, registry.sessionRoute.isCurrent,
        let session = owner.holderSession, let current = owner.holderSessionToken,
        owner.pairedPhoneID == session.pairID, !owner.sessionSlot.inBackground
      else { return nil }
      if let holder {
        guard let matching = registry.remoteSelection,
          selected.status.card == .present(matching.binding.fingerprint),
          DistinguishedName.holderLine(fromCertificate: matching.authentication.leafDER) == holder
        else { return nil }
        identity = matching
      } else {
        identity = nil
      }
      source = DemoMode.shared.sourceID
      token = current
      generation = owner.phoneSelectionGeneration
      pairID = session.pairID
      binding = selected
      route = registry.sessionRoute
    }

    /// The session exists before its first status.
    ///
    /// Observe the status before consulting the session's lock-protected,
    /// non-observable binding.
    @MainActor
    internal static func currentBinding(
      in owner: PersistentTokenRegistry
    ) -> RappHeldRequesterSession.TravelBinding? {
      guard let status = owner.holderCardStatus, status.travel,
        let candidate = owner.holderSession?.travelBinding, candidate.status == status
      else { return nil }
      return candidate
    }

    @MainActor
    internal func read(
      item: TravelDocumentMedia.Item?,
      progress: @escaping @Sendable (RappTravelProgress) -> Void
    ) async throws -> RemoteTravelResult {
      let owner = PersistentTokenRegistry.shared
      try Task.checkCancellation()
      guard isSelected, let session = owner.holderSession,
        let request = RappTravelRequest(
          fields: RemoteTravelResult.fields(for: item), certificate: identity?.binding.fingerprint),
        let lease = owner.sessionSlot.beginRequest()
      else { throw RappRequesterClientError.transport }
      defer {
        owner.sessionSlot.endRequest(lease)
        owner.yieldIdleSession()
      }
      let response = try await session.performTravel(request, for: binding, progress: progress) {
        isSelected
      }
      try Task.checkCancellation()
      guard
        let result = await Task.detached(
          priority: .userInitiated,
          operation: {
            RemoteTravelResult(response)
          }
        ).value, !Task.isCancelled, isSelected
      else { throw RappRequesterClientError.transport }
      return result
    }
  }
#endif
