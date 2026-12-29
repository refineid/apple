// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import os
  import RappEngine
  import UIKit

  extension RappCardExecutor {
    /// An unlock may resume an operation only if its VERIFY never started.
    internal final class ScsPermission: Sendable {
      private let locked = OSAllocatedUnfairLock(initialState: false)
      private let deadline: UInt64

      internal var refusal: Refusal? {
        if RappPlatformClock().monotonicMilliseconds() > deadline {
          return .expiredBeforeCredential
        }
        return locked.withLock { $0 } ? .lockedBeforeCredential : nil
      }

      internal init(deadline: UInt64) {
        self.deadline = deadline
      }

      internal func phoneLocked() {
        locked.withLock { $0 = true }
      }
    }

    /// SCS can spend only a fresh entry, on the selected local reader.
    @MainActor
    internal static func signScs(
      _ request: PhoneScsRequest, pin: SigningPin, cardAccessNumber: String?, deadline: UInt64
    ) async -> Outcome {
      let permission = ScsPermission(deadline: deadline)
      let center = NotificationCenter.default
      let lock = center.addObserver(
        forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
        object: nil, queue: nil
      ) { _ in permission.phoneLocked() }
      defer { center.removeObserver(lock) }
      if ProtectedDataLockState().isLocked { permission.phoneLocked() }
      if let refusal = permission.refusal { return .refusedBeforeCredentialTransmit(refusal) }
      guard request.isLive, request.selection.isSelected
      else { return .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch) }
      return await WebEidCancellation.$acquisition.withValue(request.token) {
        await withCard(
          cardAccessNumber: cardAccessNumber,
          operation: request.action.requiresPin2 ? .signature : .authentication,
          requiresExistingField: false, organization: nil
        ) { operations, context in
          guard let context, context.permits(), request.isLive else {
            return .refusedBeforeCredentialTransmit(.cardUnavailable)
          }
          return executeScs(
            request, pin: pin, operations: operations, context: context, permission: permission)
        }
      }
    }

    /// Resolve both the identity and the selected role on this exact card.
    ///
    /// No cached prime, held PIN, PIN-PACE or batch path is available here.
    internal static func executeScs(
      _ request: PhoneScsRequest,
      pin: SigningPin,
      operations: CardOperations,
      context: RappNearFieldSessionHolder.Context,
      permission: ScsPermission
    ) -> Outcome {
      let selection = request.selection
      guard request.isLive, context.permits(), pin.spending == .entered,
        (pin.role == .pin2) == (request.authorization.purpose == .qualified),
        (pin.role == .pin2) == (selection.signing != nil),
        let key = request.operation.keyProfile, let algorithm = request.operation.algorithm,
        let fingerprint = request.operation.scs?.certificateFingerprint
      else { return .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch) }
      let parameters = SignParameters(
        cardAccessNumber: nil, pin: pin, keyProfile: key, algorithm: algorithm,
        digest: request.authorization.digest, expectedLeaf: fingerprint, cancellation: request.token
      )
      guard
        let identity = identity(
          params: parameters, operations: operations, allowCache: false),
        identity.certificateDER == selection.leaf,
        parameters.expectedLeaf == RappCertificateFingerprint(certificate: identity.certificateDER),
        matchesScsCard(selection, operations: operations)
      else { return .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch) }
      if let refusal = scsReadiness(parameters, operations: operations, identity: identity) {
        return .refusedBeforeCredentialTransmit(refusal)
      }
      if let refusal = permission.refusal { return .refusedBeforeCredentialTransmit(refusal) }
      let authorized = context.requiring { permission.refusal == nil && request.isLive }
      if let failure = verifyCredential(
        parameters.pin, cancellation: parameters.cancellation, operations: operations,
        context: authorized)
      {
        if failure == .refusedBeforeCredentialTransmit(.cardUnavailable),
          let refusal = permission.refusal
        {
          return .refusedBeforeCredentialTransmit(refusal)
        }
        if parameters.role == .pin1 { HeldPin1.shared.clear() }
        return failure
      }
      guard authorized.permits(), parameters.cancellation?.isCancelled == false else {
        return .completionAmbiguous
      }
      return computeAndVerifySignature(
        operations: operations, identity: identity, qualified: parameters.qualified
      ) {
        authorized.permits() && parameters.cancellation?.isCancelled == false
      }
    }

    private static func matchesScsCard(
      _ selection: PhoneScsRequest.Selection, operations: CardOperations
    ) -> Bool {
      if let registration = selection.registration,
        (try? operations.resolveCredentialReferences()) != registration.registration.numbering
      {
        return false
      }
      guard selection.signing != nil else { return true }
      let live =
        (try? operations.sessionCertificate(.authentication))
        ?? (try? operations.sessionCertificate(.secondAuthentication))
      return live == selection.authentication.leafDER
    }

    private static func scsReadiness(
      _ parameters: SignParameters, operations: CardOperations, identity: Identity
    ) -> Refusal? {
      let role = parameters.role
      let probe: RetryProbeOutcome
      do {
        probe =
          try parameters.qualified
          ? operations.liveSigningStatus() : operations.liveAuthenticationStatus()
      } catch {
        if !parameters.qualified { HeldPin1.shared.clear() }
        return .retryFloor(role, .refuseUnreadable)
      }
      let allowance = operations.pristineRetryAllowance
      if !parameters.qualified {
        HeldPin1.shared.retain(after: probe, pristineAllowance: allowance)
      }
      let verdict = RetryFloor.evaluate(probeOutcome: probe, maximumAttempts: allowance)
      guard verdict == .proceed else { return .retryFloor(role, verdict) }
      switch probe {
      case .invalidated:
        return .credentialInvalidated(role)
      case .locked:
        return .credentialBlocked(role)
      case .remaining(let count) where count.isBlocked:
        return .credentialBlocked(role)
      default:
        break
      }
      let key: CardSigningKey = parameters.qualified ? .qualifiedSignature : .authentication
      guard operations.canPublishCertificate(key, leaf: identity.certificateDER) else {
        return .certificateUnavailable
      }
      return nil
    }
  }
#endif
