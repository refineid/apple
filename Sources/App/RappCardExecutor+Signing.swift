// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import Security
  import UIKit

  extension RappCardExecutor {
    @MainActor
    internal static func browserAuthentication(
      _ parameters: SignParameters
    ) async -> BrowserAuthenticationOutcome {
      let observer = Pin1ProbeObserver(deadline: parameters.approval?.deadline ?? 0)
      let center = NotificationCenter.default
      let lock = center.addObserver(
        forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
        object: nil, queue: nil
      ) { _ in observer.phoneLocked() }
      defer { center.removeObserver(lock) }
      if ProtectedDataLockState().isLocked { observer.phoneLocked() }
      let outcome = await WebEidCancellation.$acquisition.withValue(parameters.cancellation) {
        await sign(parameters, observer: observer)
      }
      return BrowserAuthenticationOutcome(
        outcome: outcome,
        preVerifyProbe: observer.preVerifyProbe,
        pristineAllowance: observer.pristineAllowance,
        authenticatedCard: observer.authenticatedCard
      )
    }

    internal static func signDocument(_ parameters: SignParameters) async -> Outcome {
      guard parameters.qualified, parameters.expectedLeaf != nil else {
        return .refusedBeforeCredentialTransmit(.certificateUnavailable)
      }
      guard let token = parameters.cancellation, !token.isCancelled else {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      return await WebEidCancellation.$acquisition.withValue(token) {
        await sign(parameters, observer: nil)
      }
    }

    private static func sign(
      _ params: SignParameters,
      observer: Pin1ProbeObserver?
    ) async -> Outcome {
      await withCard(
        cardAccessNumber: params.cardAccessNumber,
        operation: params.qualified ? .signature : .authentication,
        requiresExistingField: params.pin.requiresExistingField
          || params.approval?.resuming == true,
        organization: { plain, context in
          executeOrganizationSign(params, on: plain, context: context, observer: observer)
        },
        personal: { operations, context in
          executeSign(params, with: operations, context: context, observer: observer)
        }
      )
    }

    internal static func executeSign(
      _ params: SignParameters,
      with operations: CardOperations,
      context: RappNearFieldSessionHolder.Context?,
      observer: Pin1ProbeObserver?
    ) -> Outcome {
      guard params.cancellation?.isCancelled != true, params.permitsLogin else {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      let liveContext: RappNearFieldSessionHolder.Context?
      if let login = params.login {
        guard let context, context.source == .nearField, context.permits(),
          params.role == .pin1, params.cancellation?.isCancelled == false,
          params.expectedLeaf == login.fingerprint, login.isCurrent
        else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
        liveContext = context.requiring { login.isCurrent }
      } else if let offer = params.signingOffer, let deferred = offer.deferred {
        guard params.qualified, let context, context.source == .nearField,
          context.permits(), offer.stillSelected,
          (try? operations.sessionCertificate(.authentication))
            == deferred.registration.certificate,
          (try? operations.resolveCredentialReferences()) == deferred.registration.numbering
        else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
        liveContext = context.requiring { offer.stillSelected }
      } else {
        liveContext = context
      }
      if params.role == .pin1, liveContext == nil || observer == nil {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      return signOnCurrentCard(
        params, with: operations,
        liveContext: liveContext?.requiring { params.permitsLogin }, observer: observer)
    }

    private static func signOnCurrentCard(
      _ params: SignParameters,
      with operations: CardOperations,
      liveContext: RappNearFieldSessionHolder.Context?,
      observer: Pin1ProbeObserver?
    ) -> Outcome {
      let usePrime = params.permitsPersonalPrime && liveContext?.source == .nearField
      guard
        let identity = identity(params: params, operations: operations, allowCache: usePrime),
        let fingerprint = RappCertificateFingerprint(certificate: identity.certificateDER),
        params.pin.matches(fingerprint),
        params.expectedLeaf == nil || params.expectedLeaf == fingerprint
      else {
        observer?.clearHeld()
        return .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch)
      }
      observer?.recordCard(identity.certificateDER)

      if let refusal = checkRetryFloor(
        params, operations: operations, context: liveContext, observer: observer)
      {
        return refusal
      }
      // A cached leaf cannot establish the live card's PIN 2 first-use state.
      if !usePrime {
        let key: CardSigningKey = params.qualified ? .qualifiedSignature : .authentication
        guard operations.canPublishCertificate(key, leaf: identity.certificateDER) else {
          return .refusedBeforeCredentialTransmit(.certificateUnavailable)
        }
      }
      if let refusal = verifyBeforeSignature(
        params, operations: operations, liveContext: liveContext, observer: observer)
      {
        return refusal
      }
      liveContext?.markRoleProbed(params.role)

      guard liveContext?.permits() != false, params.cancellation?.isCancelled != true else {
        return .completionAmbiguous
      }
      // With a verified hold, the signature itself is the first credential command.
      let result = computeAndVerifySignature(
        operations: operations, identity: identity, qualified: params.qualified
      ) {
        liveContext?.permits() != false && params.cancellation?.isCancelled != true
          && observer?.beginAuthentication() != false
      }
      if let prevented = observer?.prevented { return .refusedBeforeCredentialTransmit(prevented) }
      guard liveContext?.permits() != false, params.cancellation?.isCancelled != true else {
        return .completionAmbiguous
      }
      return result
    }

    private static func verifyBeforeSignature(
      _ params: SignParameters,
      operations: CardOperations,
      liveContext: RappNearFieldSessionHolder.Context?,
      observer: Pin1ProbeObserver?
    ) -> Outcome? {
      if let verificationOutcome = verifyCredential(
        params.pin, cancellation: params.cancellation,
        operations: operations,
        context: liveContext?.requiring { observer?.beginAuthentication() ?? true }
      ) {
        if params.role == .pin1, case .rejected = verificationOutcome {
          observer?.clearHeld()
        }
        if verificationOutcome == .refusedBeforeCredentialTransmit(.cardUnavailable),
          let prevented = observer?.prevented
        {
          return .refusedBeforeCredentialTransmit(prevented)
        }
        return verificationOutcome
      }
      return nil
    }

    private static func checkRetryFloor(
      _ params: SignParameters,
      operations: CardOperations,
      context: RappNearFieldSessionHolder.Context?,
      observer: Pin1ProbeObserver?
    ) -> Outcome? {
      // Apply admission even when a previous operation kept the channel open.
      if params.role == .pin1 || context?.isRoleProbed(params.role) != true
        || operations.probedRetryCounter(role: params.role) == nil
      {
        let evaluation = evaluateRetryFloor(operations: operations, pin: params.pin)
        observer?.recordProbe(
          evaluation.probe,
          pristineAllowance: operations.pristineRetryAllowance
        )
        if let refusal = evaluation.refusal {
          return .refusedBeforeCredentialTransmit(refusal)
        }
      } else if let cached = operations.probedRetryCounter(role: params.role) {
        observer?.recordProbe(
          cached,
          pristineAllowance: operations.pristineRetryAllowance
        )
      }
      return nil
    }

    /// The pre-VERIFY counter reading and why it forbids spending `pin`, or
    /// nil refusal when it allows it (``PinAdmission``).
    private static func evaluateRetryFloor(
      operations: CardOperations,
      pin: SigningPin
    ) -> (probe: RetryProbeOutcome, refusal: Refusal?) {
      let role = pin.role
      let probe: RetryProbeOutcome
      do {
        if case .heldPin1 = pin {
          probe = try operations.liveAuthenticationStatus()
        } else {
          probe = try operations.probeRetryCounter(role: role)
        }
      } catch {
        return (.noInformation, .cardUnavailable)
      }
      switch PinAdmission(
        probe: probe,
        spending: pin.spending,
        pristineAllowance: operations.pristineRetryAllowance
      ) {
      case .proceed:
        return (probe, nil)

      case .credentialBlocked:
        return (probe, .credentialBlocked(role))

      case .credentialInvalidated:
        return (probe, .credentialInvalidated(role))

      case .retryFloor(let verdict):
        return (probe, .retryFloor(role, verdict))

      case .heldPin1Unconfirmed:
        return (probe, .heldPin1Unconfirmed)
      }
    }

    private static func verifyCredential(
      _ pin: SigningPin,
      cancellation: WebEidCancellation?,
      operations: CardOperations,
      context: RappNearFieldSessionHolder.Context?
    ) -> Outcome? {
      switch pin {
      case .enteredPin1(let entry):
        return verifyRolePin1(
          entry, cancellation: cancellation, operations: operations, context: context)

      case .heldPin1(let lease):
        guard let entry = HeldPin1.shared.entry(for: lease) else {
          return .refusedBeforeCredentialTransmit(.cardUnavailable)
        }
        if operations.probedRetryCounter(role: .pin1) == .verified { return nil }
        return verifyRolePin1(
          entry, cancellation: cancellation, operations: operations, context: context)

      case .pin2(let entry):
        return verifyRolePin2(
          entry, cancellation: cancellation, operations: operations, context: context)
      }
    }

    /// Verifies PIN 1 for this operation.
    ///
    /// Always verify newly entered digits. Only a fresh verified status
    /// can let an approved hold skip this step.
    private static func verifyRolePin1(
      _ entry: Pin1Entry,
      cancellation: WebEidCancellation?,
      operations: CardOperations,
      context: RappNearFieldSessionHolder.Context?
    ) -> Outcome? {
      let fingerprint = entry.sessionFingerprint()
      if let context, context.isNegativePin(fingerprint) {
        return .refusedBeforeCredentialTransmit(.invalidCredential(.pin1))
      }
      let outcome = verifyPin1(
        entry.issue(), with: operations, cancellation: cancellation, context: context)
      if outcome == nil {
        OperationPhaseTrace.mark("credential-verified")
      } else if case .rejected = outcome {
        context?.recordNegativePin(fingerprint, .pin1)
      }
      return outcome
    }

    private static func verifyRolePin2(
      _ entry: Pin2Entry,
      cancellation: WebEidCancellation?,
      operations: CardOperations,
      context: RappNearFieldSessionHolder.Context?
    ) -> Outcome? {
      let fingerprint = entry.sessionFingerprint()
      if let context, context.isNegativePin(fingerprint) {
        return .refusedBeforeCredentialTransmit(.invalidCredential(.pin2))
      }
      let outcome = verifyPin2(
        entry.issue(), with: operations, cancellation: cancellation, context: context)
      if case .rejected = outcome {
        context?.recordNegativePin(fingerprint, .pin2)
      }
      return outcome
    }

    internal static func computeAndVerifySignature(
      operations: CardOperations,
      identity: Identity,
      qualified: Bool,
      mayAuthenticate: () -> Bool
    ) -> Outcome {
      do {
        let raw =
          try qualified
          ? operations.computeQualifiedSignature(
            overDigest: identity.request.digest,
            algorithm: identity.request.algorithm,
            expectedSignatureLength: identity.request.expectedSignatureLength
          )
          : operations.computeAuthenticationSignature(
            overDigest: identity.request.digest,
            algorithm: identity.request.algorithm,
            expectedSignatureLength: identity.request.expectedSignatureLength,
            mayTransmit: mayAuthenticate
          )
        // Verified locally in its DER form; the wire carries the card's
        // raw value (RAPP v26.12.29 §9.2).
        guard
          let verifiable = identity.request.wireSignature(from: raw),
          identity.request.isSatisfied(by: verifiable, from: identity.publicKey)
        else {
          return .completionAmbiguous
        }
        OperationPhaseTrace.mark("signature-done")
        return .result(raw)
      } catch {
        return .completionAmbiguous
      }
    }

    /// Nil means VERIFY succeeded.
    ///
    /// Every other value is terminal for this operation and no caller
    /// may automatically resend the PIN.
    private static func verifyPin1(
      _ pin: consuming Pin1,
      with operations: CardOperations,
      cancellation: WebEidCancellation?,
      context: RappNearFieldSessionHolder.Context?
    ) -> Outcome? {
      do {
        try operations.verifyPin1(pin.consumeForSingleTransmission()) {
          context?.permits() != false && cancellation?.isCancelled != true
        }
        return nil
      } catch is CancellationError {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      } catch CardOperationError.pinRejected(let remaining) {
        return .rejected(.credential(.pin1, remaining: remaining))
      } catch CardOperationError.pinBlocked {
        return .rejected(.credential(.pin1, remaining: nil))
      } catch CardOperationError.credentialInvalidated {
        return .rejected(.credential(.pin1, remaining: nil))
      } catch {
        return .completionAmbiguous
      }
    }

    /// PIN2 sibling of `verifyPin1`; kept separate so the type system cannot
    /// route one role's credential into the other role's command.
    private static func verifyPin2(
      _ pin: consuming Pin2,
      with operations: CardOperations,
      cancellation: WebEidCancellation?,
      context: RappNearFieldSessionHolder.Context?
    ) -> Outcome? {
      do {
        try operations.verifyPin2(pin.consumeForSingleTransmission()) {
          context?.permits() != false && cancellation?.isCancelled == false
        }
        return nil
      } catch is CancellationError {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      } catch CardOperationError.pinRejected(let remaining) {
        return .rejected(.credential(.pin2, remaining: remaining))
      } catch CardOperationError.pinBlocked {
        return .rejected(.credential(.pin2, remaining: nil))
      } catch CardOperationError.credentialInvalidated {
        return .rejected(.credential(.pin2, remaining: nil))
      } catch {
        return .completionAmbiguous
      }
    }
  }
#endif
