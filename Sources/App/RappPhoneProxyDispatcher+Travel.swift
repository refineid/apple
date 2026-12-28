// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import UIKit

  extension RappPhoneProxyDispatcher {
    @MainActor
    private static func permitsTravel(_ request: RappTravelRequest, route: CardSessionRoute) -> Bool
    {
      guard PhonePersistentTokenRelay.shared.offersTravel, route.isCurrent
      else { return false }
      guard let expected = request.certificate else { return true }
      return PhonePersistentTokenRelay.shared.servedCardFingerprint == expected
    }

    @MainActor
    private static func travelSource(_ route: CardSessionRoute) -> TravelDocumentReader.ReadSource?
    {
      switch route {
      case .antenna:
        return .nearField
      case .reader(let choice):
        guard
          let slot = DocumentRegistry.shared.bindings.first(where: { $0.value == choice.document })
        else { return nil }
        return .readerSlot(slot.key, choice.document)
      case .unavailable:
        return nil
      }
    }

    internal func requestTravel(
      _ request: RappTravelRequest,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      let route = RappCardRoute.current
      guard !sessionEnded, await Self.permitsTravel(request, route: route) else {
        try? await coordinator.requestInvalidOrUnsupported(operationID: operationID)
        return
      }
      await RappNearFieldSessionHolder.shared.closeSession(.promptShown)
      let saved =
        request.certificate == nil
        ? nil
        : resolvedCardAccessNumber(isReader: route.usesReader).flatMap(
          CardAccessNumber.init(digits:))
      let prompt = TravelDisclosure.Prompt(
        session: session, operation: operationID, device: requesterName,
        fields: request.fields, hasAccess: saved != nil)
      do {
        guard !sessionEnded, await Self.permitsTravel(request, route: route),
          let access = await TravelDisclosure.shared.ask(
            prompt, access: saved, coordinator: coordinator),
          !sessionEnded, await Self.permitsTravel(request, route: route)
        else {
          if await Self.permitsTravel(request, route: route) {
            try? await coordinator.deny(operationID: operationID)
          } else {
            try? await coordinator.cardError(operationID: operationID)
          }
          return
        }
        travelAccess[operationID] = (route, access)
        try await coordinator.approve(operationID: operationID)
      } catch {
        travelAccess.removeValue(forKey: operationID)
        try? await coordinator.operationFailed(operationID: operationID)
      }
    }

    internal func executeTravel(
      _ request: RappTravelRequest,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator
    ) async {
      let route = RappCardRoute.current
      guard let grant = travelAccess.removeValue(forKey: operationID), grant.route == route,
        let source = await Self.travelSource(route),
        await Self.permitsTravel(request, route: route)
      else {
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      let leaf = await MainActor.run {
        DocumentRegistry.shared.servedDocument(on: route)?.certificates.auth?.leafDER
      }
      do {
        try await TravelDisclosure.shared.run(session: session, operation: operationID) {
          guard await Self.permitsTravel(request, route: route) else { throw CancellationError() }
          let transfer = TravelTransfer(coordinator: coordinator, operation: operationID)
          let result = try await transfer.acquire(
            request, source: source, access: grant.access, leaf: leaf)
          try Task.checkCancellation()
          guard await Self.permitsTravel(request, route: route) else { throw CancellationError() }
          try await coordinator.completeTravel(result, operationID: operationID) {
            Self.permitsTravel(request, route: route)
          }
        }
      } catch {
        let permitted = await Self.permitsTravel(request, route: route)
        let failure = error as? TravelDocumentReader.ReadError
        if permitted, failure == nil || failure == .readFailed {
          try? await coordinator.operationFailed(operationID: operationID)
        } else {
          try? await coordinator.cardError(operationID: operationID)
        }
      }
    }

  }
#endif
