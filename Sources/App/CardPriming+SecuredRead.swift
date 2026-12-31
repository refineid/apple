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

    /// The authentication identity and evidence for later discovery.
    internal struct Identity: Sendable {
      /// CryptoTokenKit instance ID derived from the printed serial.
      internal let instance: TokenInstanceID

      /// Authentication certificate DER.
      internal let certificate: Data
      internal let signingCheck: PrimedIdentity.SigningCheck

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
        check = certificate != nil ? .eligible : Self.restriction(operations)
      }

      /// Authentication setup never opens either qualified certificate file.
      internal static func deferred(_ operations: CardOperations) -> PrimedIdentity.SigningCheck {
        guard let numbering = operations.resolvedNumbering, numbering != .organization else {
          return .unavailable
        }
        return (try? operations.signingReadiness()) ?? .unavailable
      }

      private static func restriction(_ operations: CardOperations) -> PrimedIdentity.SigningCheck {
        guard operations.resolvedNumbering == .estonian2025,
          (try? operations.signingReadiness()) == .initialPin2
        else { return .unavailable }
        return .initialPin2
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
      let identity = try Self.readIdentity(operations: operations)
      sheet.reach(.stored)
      try store(identity)
      let credentialReport = try? operations.setupCredentialReport()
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
      let certificate = try operations.sessionCertificate(.authentication)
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
        signingCheck: SigningEvidence.deferred(operations),
        issuer: issuer,
        chipSerial: serials.chipSerial,
        printedSerial: serials.printedSerial,
        cardNumbering: operations.resolvedNumbering,
        activationCheck: activationCheck)
    }

    /// Reuse public material only for the same live organization identity.
    ///
    /// The antenna answer identifies a model. Fresh authentication DER and
    /// chip serial bind the stored record to this PIN 1 channel. A qualified
    /// leaf must still pass the current session's signing readiness check.
    internal static func organizationPrime(
      certificate: Data,
      serial: ChipSerial,
      check: PrimedIdentity.ActivationCheck,
      operations: CardOperations,
      previous: OrganizationPrime?
    ) -> OrganizationPrime? {
      guard operations.resolvedNumbering == .organization else { return nil }
      let same = previous?.chipSerial == serial && previous?.certificateDER == certificate
      let cached = same ? previous : nil
      let issuer = ChainMaterialCache.shared.issuer(
        for: certificate,
        cardIssuer: {
          if let issuer = cached?.issuerDER,
            CertificateIssuer.isDirectlyIssued(certificate, by: issuer, at: Date())
          {
            return issuer
          }
          return try? operations.readCertificate(.issuing)
        },
        cardRoot: { nil })
      let signing: Data?
      if let der = cached?.signatureCertificateDER, der != certificate,
        CertificateFacts(der: der)?.isAuthenticationLeaf == false,
        let leaf = CertBundle(leafDER: der, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date())
      {
        signing = (try? operations.signingReadiness()) == .onDemand ? der : nil
      } else {
        // A missing file can leave another file selected. Read this one last.
        signing = operations.readSigningCertificateForActivatedCard()
      }
      return OrganizationPrime(
        certificate: certificate, issuer: issuer, signatureCertificate: signing,
        chipSerial: serial, activationCheck: check)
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
