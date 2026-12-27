// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD

  import CardCore
  import Foundation
  import Security

  /// The setup flow that teaches this device the card.
  ///
  /// The reads behind the secure channel are platform-neutral; the field
  /// that carries them lives in the iOS extensions of this type.
  internal enum CardPriming {
    /// Stores the identity while the card is still in the field.
    internal typealias StoreIdentity = (Identity) throws -> Void

    internal struct RecoveryRequired: Error {
      internal let report: CredentialProbeReport
    }

    /// The identity a first prime stores: everything the token
    /// extension's mint and a later signature need from the card.
    internal struct Identity: Sendable {
      /// CryptoTokenKit instance ID derived from the printed serial.
      internal let instance: TokenInstanceID

      /// Authentication certificate DER.
      internal let certificate: Data
      internal var signing: SigningEvidence?

      /// Issuing certificate DER when the cache or the card supplied it.
      internal let issuer: Data?

      /// Chip serial retained for exact reconstruction.
      internal let chipSerial: ChipSerial

      /// Printed serial or document number used to build ``instance``.
      internal let printedSerial: PrintedSerial

      /// Credential reference numbering observed on the live card.
      internal let cardNumbering: CredentialReferenceSet?

      /// Proof that the live card passed the publication check.
      internal let activationCheck: PrimedIdentity.ActivationCheck
    }

    /// What the one field reads off a card this device has never primed.
    internal struct Payload: Sendable {
      /// The identity, stored before the rest of the hold's reads.
      internal let identity: Identity

      /// The credential counters read in this same hold.
      ///
      /// Read here because the recovery route decided right after this
      /// hold is what consumes them; nothing stores them as a lasting
      /// claim about the card.
      internal let credentialReport: CredentialProbeReport?
    }

    /// Only a live publication check on the same insertion can establish signing.
    internal struct SigningEvidence: Sendable {
      internal let certificate: Data?
      internal let check: PrimedIdentity.SigningCheck

      internal init(operations: CardOperations) {
        certificate = operations.readSigningCertificateForActivatedCard()
        if certificate != nil {
          check = .eligible
        } else if operations.resolvedNumbering == .estonian2025,
          (try? operations.readPinChangeRecord(role: .pin2)) == .unchanged,
          case .remaining(let count)? = operations.probedRetryCounter(role: .pin2),
          !count.isBlocked,
          RetryFloor.evaluate(
            freshReading: count, maximumAttempts: operations.pristineRetryAllowance
          ) == .proceed
        {
          check = .initialPin2
        } else {
          check = .unavailable
        }
      }
    }

    /// Reads the identity behind the established secure channel, stores
    /// it, then reads the counters for recovery.
    ///
    /// `sheet` reaches the certificate step before the identity read and
    /// the stored step before the store; a throw leaves the step it broke
    /// in running for the caller to fail.
    ///
    /// Failure to offer signing never stops authentication setup.
    internal static func readSecuredPayload(
      operations: CardOperations,
      sheet: NearFieldSheet,
      store: StoreIdentity
    ) throws -> Payload {
      sheet.reach(.certificate)
      var identity = try Self.readIdentity(operations: operations)
      if identity.signing == nil { identity.signing = SigningEvidence(operations: operations) }
      sheet.reach(.stored)
      try store(identity)
      let credentialReport = try? operations.probeCredentials()
      return Payload(identity: identity, credentialReport: credentialReport)
    }

    /// The reads behind the secure channel, validated into an identity.
    ///
    /// PIN1 is not sent. The certificate is public and the secure channel
    /// is the only thing it needs, so setup asks the card for nothing it
    /// will not use. The issuer comes from the cache when one matches and
    /// from the card otherwise.
    private static func readIdentity(
      operations: CardOperations
    ) throws -> Identity {
      let certificate = try operations.readCertificate(.authentication)
      #if os(iOS)
        OperationPhaseTrace.mark("priming-read-cert-ok")
      #endif
      let activationCheck = try Self.activationCheck(
        certificate: certificate,
        operations: operations
      )
      #if os(iOS)
        OperationPhaseTrace.mark("priming-read-activation-ok")
      #endif
      // Collect both citizen leaves before any issuer lookup can leave the
      // eID application. Activation established the live PIN 2 eligibility.
      let signing: SigningEvidence?
      if operations.resolvedNumbering == .citizen {
        signing = SigningEvidence(operations: operations)
        #if os(iOS)
          OperationPhaseTrace.mark("priming-read-signing-ok")
        #endif
      } else {
        signing = nil
      }
      let serials = try operations.readCardIdentitySerials()
      #if os(iOS)
        OperationPhaseTrace.mark("priming-read-serials-ok")
      #endif
      let instance = TokenInstanceID(printedSerial: serials.printedSerial)
      guard SecCertificateCreateWithData(nil, certificate as CFData) != nil else {
        throw Failure.certificateUnreadable
      }
      let issuer = ChainMaterialCache.shared.issuer(
        for: certificate,
        cardIssuer: { try? operations.readCertificate(.issuing) },
        cardRoot: { nil }
      )
      return Identity(
        instance: instance,
        certificate: certificate,
        signing: signing,
        issuer: issuer,
        chipSerial: serials.chipSerial,
        printedSerial: serials.printedSerial,
        cardNumbering: operations.resolvedNumbering,
        activationCheck: activationCheck)
    }

    /// Store only identities admitted by the same live check as the token driver.
    internal static func activationCheck(
      certificate: Data,
      operations: CardOperations
    ) throws -> PrimedIdentity.ActivationCheck {
      switch try operations.certificatePublication(
        for: .authentication, authenticationCertificate: certificate)
      {
      case .activationRequired(let activation, let needs):
        throw Failure.activationRequired(
          activation: activation,
          needs: needs,
          pinLengths: try operations.readCardPinLengths())

      case .ready:
        return .passed

      case .unavailable:
        if operations.activationConfirmed, let report = try? operations.probeCredentials() {
          throw RecoveryRequired(report: report)
        }
        if case .remaining(let count) = operations.probedRetryCounter(role: .pin1),
          RetryFloor.evaluate(freshReading: count) == .refuseLowAttempts
        {
          throw Failure.pin1LowAttempts(count)
        }
        throw Failure.certificateUnreadable
      }
    }
  }

#endif
