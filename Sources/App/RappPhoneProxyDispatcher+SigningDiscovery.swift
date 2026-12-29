// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import os
  import RappEngine
  import UIKit

  extension PhonePersistentTokenRelay {
    internal struct SigningOrigin: Equatable, Sendable {
      internal let route: CardSessionRoute
      internal let generation: UUID?
      internal let authentication: RappCertificateFingerprint?
    }

    internal final class SigningLifetime: Equatable, Sendable {
      internal let identifier = UUID()
      private let active = OSAllocatedUnfairLock(initialState: true)

      internal var isActive: Bool { active.withLock { $0 } }

      internal static func == (left: SigningLifetime, right: SigningLifetime) -> Bool {
        left === right
      }

      internal func revoke() {
        active.withLock { $0 = false }
      }
    }

    /// An invitation to check the signing file, scoped to a single registration.
    internal struct DeferredSigning: Equatable, Sendable {
      internal let epoch: UUID
      internal let registration: PrimeStore.Registration
      internal let lifetime: SigningLifetime
      internal let authentication: RappCertificateFingerprint

      internal var isCurrent: Bool {
        lifetime.isActive && OrganizationCardStore.kind() == .personal
          && registration.isCurrent && lifetime.isActive
      }
    }

    internal var deferredSigning: DeferredSigning? {
      let route = DocumentRegistry.shared.sessionRoute
      guard case .antenna = route, route.isCurrent,
        UIApplication.shared.isProtectedDataAvailable,
        OrganizationCardStore.kind() == .personal,
        let registration = PrimeStore.registration, registration.signingCheck == .onDemand,
        let auth = CertBundle(
          leafDER: registration.certificate, issuerDER: nil, role: .authentication),
        auth.isCurrent(at: Date()),
        let fingerprint = RappCertificateFingerprint(certificate: registration.certificate),
        refusedSigningLeaf != fingerprint
      else { return nil }
      return DeferredSigning(
        epoch: cardEpoch, registration: registration, lifetime: signingLifetime,
        authentication: fingerprint)
    }

    internal func accepts(_ offer: SigningOffer) -> Bool {
      guard offer.expires >= Date() else { return false }
      if let deferred = offer.deferred { return deferredSigning == deferred }
      return signingOffer == offer
    }

    internal func refuse(_ deferred: DeferredSigning, initialPin2: Bool) {
      guard deferredSigning == deferred else { return }
      deferred.lifetime.revoke()
      if !deferred.registration.restrictSigning(initialPin2: initialPin2) {
        refusedSigningLeaf = deferred.authentication
      }
      reportCardStatus()
    }

    /// A valid answer belongs to the requesting session only.
    internal func qualifiedOffer(
      _ result: RappCardExecutor.Outcome, for deferred: DeferredSigning, initialPin2: Bool
    ) -> SigningOffer? {
      guard deferredSigning == deferred else { return nil }
      if case .refusedBeforeCredentialTransmit(.certificateUnavailable) = result {
        refuse(deferred, initialPin2: initialPin2)
      }
      guard case .result(let der) = result else { return nil }
      guard der != deferred.registration.certificate,
        let leaf = CertBundle(leafDER: der, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date()),
        let fingerprint = RappCertificateFingerprint(certificate: der)
      else {
        refuse(deferred, initialPin2: false)
        return nil
      }
      return SigningOffer(
        epoch: deferred.epoch, authentication: deferred.authentication,
        signing: fingerprint, der: der, expires: leaf.validity.upperBound, deferred: deferred)
    }
  }

  extension RappPhoneProxyDispatcher {
    /// A new request replaces any earlier selection even when the new read fails.
    internal func readQualifiedLeaf(
      operationID: RappOperationIdentifier, coordinator: RappConnectionCoordinator
    ) async {
      guard !sessionEnded, !Task.isCancelled else { return }
      selectedSigningOffer = nil
      signingRead = operationID
      let cancellation = WebEidCancellation()
      readCancellation = cancellation
      defer {
        if signingRead == operationID { signingRead = nil }
        if readCancellation === cancellation { readCancellation = nil }
      }
      let offer = await WebEidCancellation.$acquisition.withValue(cancellation) {
        await signingCertificate(operationID: operationID, coordinator: coordinator)
      }
      guard !sessionEnded, signingRead == operationID, !Task.isCancelled,
        let offer,
        await MainActor.run(body: {
          RappCardRoute.current.isCurrent && PhonePersistentTokenRelay.shared.accepts(offer)
        }), signingRead == operationID
      else {
        try? await coordinator.cardError(operationID: operationID)
        return
      }
      // A timer and the final tap may cross. Only an accepted result selects the leaf.
      signingRead = nil
      if (try? await coordinator.advanceSigningRead(
        operationID: operationID, certificate: offer.der)) == true,
        !sessionEnded, !Task.isCancelled, readCancellation === cancellation
      {
        selectedSigningOffer = offer
      }
    }

    private func signingCertificate(
      operationID: RappOperationIdentifier, coordinator: RappConnectionCoordinator
    ) async -> PhonePersistentTokenRelay.SigningOffer? {
      if let available = await PhonePersistentTokenRelay.shared.signingOffer { return available }
      guard let deferred = await PhonePersistentTokenRelay.shared.deferredSigning,
        !RappCardRoute.current.usesReader, let cancelled = readCancellation,
        signingRead == operationID, !cancelled.isCancelled
      else { return nil }
      let waiting = await !RappNearFieldSessionHolder.shared.isWarm
      if waiting {
        try? await coordinator.reportProgress(operationID: operationID, event: .waitingForCard)
      }
      let initial = OSAllocatedUnfairLock(initialState: false)
      let result = await acquireSigningLeaf(
        deferred, operationID: operationID, coordinator: coordinator, cancelled: cancelled,
        initial: initial)
      if waiting {
        try? await coordinator.reportProgress(operationID: operationID, event: .cardWaitEnded)
      }
      guard !sessionEnded, signingRead == operationID, !Task.isCancelled else { return nil }
      return await MainActor.run {
        guard RappCardRoute.current.isCurrent else { return nil }
        return PhonePersistentTokenRelay.shared.qualifiedOffer(
          result, for: deferred, initialPin2: initial.withLock { $0 })
      }
    }

    private func acquireSigningLeaf(
      _ deferred: PhonePersistentTokenRelay.DeferredSigning,
      operationID: RappOperationIdentifier,
      coordinator: RappConnectionCoordinator,
      cancelled: WebEidCancellation,
      initial: OSAllocatedUnfairLock<Bool>
    ) async -> RappCardExecutor.Outcome {
      guard !cancelled.isCancelled,
        (try? await coordinator.advanceSigningRead(operationID: operationID, certificate: nil))
          == true,
        await holderReady(
          operationID: operationID, coordinator: coordinator, reportsProgress: false),
        (try? await coordinator.advanceSigningRead(operationID: operationID, certificate: nil))
          == true,
        !cancelled.isCancelled, !Task.isCancelled,
        let number = resolvedCardAccessNumber(isReader: false), deferred.isCurrent
      else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
      return await RappCardExecutor.withCard(
        cardAccessNumber: number, operation: .identity, requiresExistingField: false,
        organization: nil
      ) { operations, context in
        guard context?.source == .nearField, context?.permits() == true,
          deferred.isCurrent, !cancelled.isCancelled
        else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
        return RappCardExecutor.deferredCertificate(
          deferred.registration, on: operations, initial: initial)
      }
    }
  }

  extension RappCardExecutor {
    /// Read public material only.
    ///
    /// A different card or an interrupted read
    /// leaves the registered offer intact. A definite restriction withdraws it.
    internal static func deferredCertificate(
      _ registration: PrimeStore.Registration,
      on operations: CardOperations,
      initial: OSAllocatedUnfairLock<Bool>
    ) -> Outcome {
      do {
        switch try operations.discoverSigningCertificate(
          authentication: registration.certificate, numbering: registration.numbering)
        {
        case .certificate(let der):
          return .result(der)
        case .initialPin2:
          initial.withLock { $0 = true }
          return .refusedBeforeCredentialTransmit(.certificateUnavailable)
        case .restricted:
          return .refusedBeforeCredentialTransmit(.certificateUnavailable)
        case .differentCard:
          return .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch)
        }
      } catch {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
    }
  }
#endif
