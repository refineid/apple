// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import Security

  extension RappCardExecutor {
    internal static func browserAuthentication(
      _ parameters: SignParameters
    ) async -> BrowserAuthenticationOutcome {
      let observer = Pin1ProbeObserver()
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
      guard params.cancellation?.isCancelled != true else {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      let liveContext: RappNearFieldSessionHolder.Context?
      if let offer = params.signingOffer, let deferred = offer.deferred {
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
      return signOnCurrentCard(
        params, with: operations, liveContext: liveContext, observer: observer)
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
        params.expectedLeaf == nil
          || params.expectedLeaf == RappCertificateFingerprint(certificate: identity.certificateDER)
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
      if let verificationOutcome = verifyCredential(
        params.pin, cancellation: params.cancellation,
        operations: operations,
        context: liveContext
      ) {
        if params.role == .pin1, case .rejected = verificationOutcome {
          observer?.clearHeld()
        }
        return verificationOutcome
      }
      liveContext?.markRoleProbed(params.role)

      guard params.cancellation?.isCancelled != true, liveContext?.permits() != false else {
        return .completionAmbiguous
      }
      let result = computeAndVerifySignature(
        operations: operations,
        identity: identity,
        qualified: params.qualified
      )
      return liveContext?.permits() != false ? result : .completionAmbiguous
    }

    private static func checkRetryFloor(
      _ params: SignParameters,
      operations: CardOperations,
      context: RappNearFieldSessionHolder.Context?,
      observer: Pin1ProbeObserver?
    ) -> Outcome? {
      // Check the card again before spending a newly entered PIN 1,
      // including when a previous operation kept this NFC session open.
      if params.pin.isFreshEntry || context?.isRoleProbed(params.role) != true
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
        probe = try operations.probeRetryCounter(role: role)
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
      case .enteredPin1(let entry), .heldPin1(let entry):
        verifyRolePin1(entry, cancellation: cancellation, operations: operations, context: context)

      case .pin2(let entry):
        verifyRolePin2(entry, cancellation: cancellation, operations: operations, context: context)
      }
    }

    /// Verifies PIN 1 for this operation.
    ///
    /// The card keeps no verified state from one signature to the next on
    /// a held channel: a PSO sent without a fresh VERIFY is refused with
    /// security status not satisfied.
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
      qualified: Bool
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
            expectedSignatureLength: identity.request.expectedSignatureLength
          )
        // Verified locally in its DER form; the wire carries the card's
        // raw value (RAPP v26.12.27 §9.2).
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
          cancellation?.isCancelled != true && context?.permits() != false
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
          cancellation?.isCancelled == false && context?.permits() != false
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

    /// The certificate an organization card's prime holds for `slot`.
    private static func organizationCertificate(
      _ prime: OrganizationPrime,
      slot: CertificateSlot
    ) -> Data? {
      switch slot {
      case .authentication:
        prime.certificateDER

      case .qualifiedSignature:
        prime.signatureCertificateDER

      default:
        nil
      }
    }

    private static func cachedCertificate(params: SignParameters) -> Data? {
      if OrganizationCardStore.kind() == .organization {
        guard case .organization(let prime)? = PhoneCardPrime.current else { return nil }
        return organizationCertificate(prime, slot: params.slot)
      }
      guard params.slot == .authentication else { return nil }
      return PrimeStore.selectedIdentity?.certDER
    }

    internal static func identity(
      params: SignParameters,
      operations: CardOperations,
      allowCache: Bool
    ) -> Identity? {
      let cachedCertData = allowCache ? cachedCertificate(params: params) : nil
      let readFromCard: Data? = {
        guard cachedCertData == nil else { return nil }
        return (try? operations.sessionCertificate(params.slot))
          ?? (try? operations.sessionCertificate(
            params.slot == .qualifiedSignature
              ? .secondQualifiedSignature : .secondAuthentication
          ))
      }()
      guard
        let certificateData = cachedCertData ?? readFromCard,
        let certificate = SecCertificateCreateWithData(
          nil, certificateData as CFData
        ),
        let publicKey = SecCertificateCopyKey(certificate),
        CardKeyProfile.resolve(fromPublicKey: publicKey) == params.keyProfile.cardKeyProfile,
        let request = SignRequest.resolve(
          profile: params.keyProfile.cardKeyProfile,
          algorithm: params.algorithm.signingAlgorithm,
          digest: params.digest
        )
      else {
        return nil
      }
      return Identity(
        certificateDER: certificateData, publicKey: publicKey, request: request)
    }
  }
#endif
