// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine
  import Security

  /// One selected NFC registration attached only to a fresh Web eID prompt.
  internal struct RegisteredWebLogin: Sendable {
    internal let registration: PrimeStore.Registration
    internal let fingerprint: RappCertificateFingerprint

    internal var isCurrent: Bool {
      OrganizationCardStore.kind() == .personal && registration.isCurrent
        && CertBundle(leafDER: registration.certificate, issuerDER: nil, role: .authentication)?
          .isCurrent(at: Date()) == true
    }

    @MainActor
    internal static func selected(for expected: RappCertificateFingerprint) -> Self? {
      guard case .antenna = RappCardRoute.current, RappCardRoute.current.isCurrent,
        PhonePersistentTokenRelay.shared.servedCardFingerprint == expected,
        let selected = PrimeStore.registration, selected.generation != nil,
        RappCertificateFingerprint(certificate: selected.certificate) == expected
      else { return nil }
      let login = Self(registration: selected, fingerprint: expected)
      return login.isCurrent && RappCardRoute.current.isCurrent ? login : nil
    }
  }

  extension RappCardExecutor {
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
        if let login = params.login {
          return try? operations.authenticationLeaf(for: login.registration)
        }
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
