// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import os
  import RappEngine
  import Security

  internal typealias RappNfcCardExecutor = RappCardExecutor

  /// The physical-card boundary for the iPhone RAPP proxy.
  ///
  /// Each call connects through an attached card reader or an NFC hold. Safe reads
  /// never accept credentials. Consequential calls validate the live certificate
  /// and retry state before constructing a one-shot PIN transmission. Once that
  /// transmission begins, every unclassified transport/card failure is completion-ambiguous
  /// rather than permission to retry.
  internal enum RappCardExecutor {
    internal enum Refusal: Sendable, Equatable {
      case cardUnavailable
      case certificateUnavailable
      case credentialBlocked(CredentialRole)
      case credentialInvalidated(CredentialRole)
      case expiredBeforeCredential
      /// The PIN 1 counter shows a refusal since the held PIN 1 was
      /// accepted, so the held value was not sent (RAPP v26.12.29 §11 item
      /// 2).
      case heldPin1Unconfirmed
      case invalidCredential(CredentialRole)
      case keyOrAlgorithmMismatch
      case lockedBeforeCredential
      case retryFloor(CredentialRole, RetryFloorVerdict)
    }

    internal enum Rejection: Sendable, Equatable {
      case cardAccessNumber
      case credential(CredentialRole, remaining: RetryCount?)
    }

    internal enum Outcome: Sendable, Equatable, NearFieldOutcome {
      case completionAmbiguous
      case refusedBeforeCredentialTransmit(Refusal)
      case rejected(Rejection)
      case result(Data)

      internal static var cancelledAfterDispatch: Self { .completionAmbiguous }

      /// Whether the operation has the card's result.
      internal var isResult: Bool {
        if case .result = self { return true }
        return false
      }

      /// The step an outcome without the card's result broke at.
      internal var failedStep: NearFieldStep? {
        switch self {
        case .result:
          nil

        case .rejected(.cardAccessNumber), .refusedBeforeCredentialTransmit(.cardUnavailable):
          .secureChannel

        case .refusedBeforeCredentialTransmit(.certificateUnavailable),
          .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch):
          .certificate

        case .rejected(.credential), .refusedBeforeCredentialTransmit:
          .credential

        case .completionAmbiguous:
          .signature
        }
      }

      /// Whether the card answered the operation.
      internal var cardAnswered: Bool {
        switch self {
        case .result, .rejected:
          true

        case .refusedBeforeCredentialTransmit(let refusal):
          refusal != .cardUnavailable

        case .completionAmbiguous:
          false
        }
      }
    }

    /// What one browser authentication answered, paired with the pre-VERIFY
    /// PIN 1 counter reading and the certificate fingerprint of the card
    /// that signed.
    internal struct BrowserAuthenticationOutcome: Sendable, Equatable {
      internal let outcome: Outcome
      internal let preVerifyProbe: RetryProbeOutcome?
      internal let pristineAllowance: UInt8
      internal let authenticatedCard: RappCertificateFingerprint?

      /// How this authentication settles ``HeldPin1`` for `card`.
      internal func pin1Settlement(
        spending pin1: SigningPin, for action: RappOperationDriver.OperationKind
      ) -> CardBoundPin1<RappCertificateFingerprint>.Settlement {
        switch outcome {
        case .result:
          return loginSettlement(spending: pin1, for: action)

        case .completionAmbiguous, .rejected(.cardAccessNumber),
          .rejected(.credential(.pin1, _)),
          .refusedBeforeCredentialTransmit(.invalidCredential(.pin1)),
          .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch),
          .refusedBeforeCredentialTransmit(.certificateUnavailable):
          return .clear

        case .refusedBeforeCredentialTransmit(.cardUnavailable):
          return .cardUnavailable

        case .refusedBeforeCredentialTransmit(.lockedBeforeCredential),
          .refusedBeforeCredentialTransmit(.heldPin1Unconfirmed),
          .refusedBeforeCredentialTransmit(.retryFloor(.pin1, _)),
          .refusedBeforeCredentialTransmit(.credentialBlocked(.pin1)),
          .refusedBeforeCredentialTransmit(.credentialInvalidated(.pin1)):
          return .probed(
            preVerifyProbe ?? .noInformation,
            pristineAllowance: pristineAllowance
          )

        default:
          if let probe = preVerifyProbe {
            return .probed(probe, pristineAllowance: pristineAllowance)
          }
          return .unchanged
        }
      }

      private func loginSettlement(
        spending pin1: SigningPin, for action: RappOperationDriver.OperationKind
      ) -> CardBoundPin1<RappCertificateFingerprint>.Settlement {
        switch pin1 {
        case .enteredPin1(let entry):
          guard action == .browserAuthenticate || action == .webEidAuthenticate else {
            return .probed(preVerifyProbe ?? .noInformation, pristineAllowance: pristineAllowance)
          }
          return .accepted(
            entry,
            preVerifyProbe: preVerifyProbe ?? .noInformation,
            card: authenticatedCard,
            pristineAllowance: pristineAllowance
          )

        case .heldPin1:
          return .probed(
            preVerifyProbe ?? .noInformation,
            pristineAllowance: pristineAllowance
          )

        case .pin2:
          return .unchanged
        }
      }
    }

    /// The PIN a signature spends (RAPP v26.12.29 section 8.2 item 3, section
    /// 11 item 2).
    ///
    /// The held case carries a revocable lease. Each transmission consumes
    /// a single-use PIN from the entry.
    internal enum SigningPin: Sendable {
      /// PIN 1 the holder typed for this browser authentication.
      case enteredPin1(Pin1Entry)
      /// PIN 1 held from an earlier operation the card accepted; spent only
      /// while the card's PIN 1 counter shows no refusal since.
      case heldPin1(HeldPin1.Lease)
      /// PIN 2 the holder typed for this signature or batch.
      case pin2(Pin2Entry)

      internal var role: CredentialRole {
        switch self {
        case .enteredPin1, .heldPin1:
          .pin1

        case .pin2:
          .pin2
        }
      }

      /// Where the PIN comes from, for the counter check before it is sent.
      internal var spending: PinAdmission.Spending {
        switch self {
        case .heldPin1:
          .heldPin1

        case .enteredPin1, .pin2:
          .entered
        }
      }

    }

    internal struct SignParameters {
      internal let cardAccessNumber: String?
      internal let pin: SigningPin
      internal let keyProfile: RappOperationDriver.KeyProfile
      internal let algorithm: RappOperationDriver.SignatureAlgorithm
      internal let digest: Data
      internal var expectedLeaf: RappCertificateFingerprint?
      internal var cancellation: WebEidCancellation?
      internal var signingOffer: PhonePersistentTokenRelay.SigningOffer?
      internal var login: RegisteredWebLogin?
      internal var approval: HeldPin1.Login?

      internal var role: CredentialRole { pin.role }

      /// Whether this is a qualified signature, with PIN 2.
      internal var qualified: Bool { pin.role == .pin2 }

      /// A personal NFC prime can supply only an unbound PIN 1 operation.
      ///
      /// A qualified signature needs fresh evidence from the card even when a
      /// previous read of the signing certificate succeeded.
      internal var permitsPersonalPrime: Bool { !qualified && expectedLeaf == nil }

      /// The certificate whose key signs.
      internal var slot: CertificateSlot { qualified ? .qualifiedSignature : .authentication }
    }

    internal struct Identity {
      internal let certificateDER: Data
      internal let publicKey: SecKey
      internal let request: SignRequest
    }

    internal static func readCertificate(
      cardAccessNumber: String?,
      observeSigning: (@Sendable (CardPriming.SigningEvidence) -> Void)?
    ) async -> Outcome {
      // Reuse bytes only on the captured reader route. Publication still
      // depends on live activation, PIN status and the same insertion.
      let route = RappCardRoute.current
      let selected = await MainActor.run { () -> Data? in
        guard route.usesReader, observeSigning == nil else { return nil }
        return DocumentRegistry.shared.servedDocument(on: route)?.certificates.auth?.leafDER
      }
      return await withCard(cardAccessNumber: cardAccessNumber, operation: .identity) {
        operations in
        guard
          let cert = selected ?? (try? operations.sessionCertificate(.authentication))
            ?? (try? operations.sessionCertificate(.secondAuthentication)),
          operations.canPublishCertificate(.authentication, leaf: cert)
        else {
          return .refusedBeforeCredentialTransmit(.certificateUnavailable)
        }
        observeSigning?(CardPriming.SigningEvidence(operations: operations))
        return .result(cert)
      }
    }

    internal static func withCard(
      cardAccessNumber: String?,
      operation: NearFieldOperation,
      _ work: @escaping @Sendable (CardOperations) -> Outcome
    ) async -> Outcome {
      await withCard(
        cardAccessNumber: cardAccessNumber,
        operation: operation,
        requiresExistingField: false,
        organization: nil,
        personal: { operations, _ in work(operations) }
      )
    }

    /// Runs `work` on the card in an attached reader, or else on the
    /// phone's own antenna with the sheet drawing the meter of
    /// `operation`.
    ///
    /// On the antenna a personal card opens with `cardAccessNumber`. The
    /// phone's organization card opens only with the PIN an operation
    /// spends, so `organization` runs instead, on the field's plain
    /// channel, and runs its own PACE; an operation without it, such as a
    /// certificate read the prime does not answer, finds no card.
    internal static func withCard(
      cardAccessNumber: String?,
      operation: NearFieldOperation,
      requiresExistingField: Bool,
      organization: (
        @Sendable (CardOperations, RappNearFieldSessionHolder.Context) -> Outcome
      )?,
      personal work:
        @escaping @Sendable (
          CardOperations,
          RappNearFieldSessionHolder.Context?
        ) -> Outcome
    ) async -> Outcome {
      let route = RappCardRoute.current
      guard await route.isCurrent else { return .refusedBeforeCredentialTransmit(.cardUnavailable) }
      if case .reader(let choice) = route {
        switch await RappReaderSessionHolder.shared.execute(
          choice: choice, cardAccessNumber: cardAccessNumber, work)
        {
        case .connected(let outcome):
          return outcome

        case .wrongCardAccessNumber:
          return .rejected(.cardAccessNumber)

        case .failed:
          return .refusedBeforeCredentialTransmit(.cardUnavailable)
        }
      }
      OrganizationCardStore.synchronize()
      if OrganizationCardStore.kind() == .organization {
        guard let organization else {
          return .refusedBeforeCredentialTransmit(.cardUnavailable)
        }
        return await RappNearFieldSessionHolder.shared.execute(
          opening: .organizationCard,
          operation: operation,
          requiresExistingField: requiresExistingField,
          organization
        ) ?? .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      guard let cardAccessNumber else {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      guard
        let result = await RappNearFieldSessionHolder.shared.execute(
          opening: .cardAccessNumber(cardAccessNumber),
          operation: operation,
          requiresExistingField: requiresExistingField,
          work
        )
      else {
        return .refusedBeforeCredentialTransmit(.cardUnavailable)
      }
      return result
    }
  }
#endif
