// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation
import RappEngine
import Security

#if os(iOS)
  internal struct SafariPhoneLogin {
    internal let certificate: SecCertificate
    internal let publicKey: SecKey
    internal let profile: CardKeyProfile
    internal let pairing: PersistentTokenPairing

    internal func webSignature(
      _ request: SignRequest,
      _ relayAlgorithm: RappOperationDriver.SignatureAlgorithm
    ) throws -> Data? {
      let disposition = WebEidTokenSignPolicy.evaluate(
        snapshot: WebEidFreshPinLeaseStore.shared.inspectLeases(matchingDigest: request.digest))
      switch disposition {
      case .indeterminate, .terminated:
        throw TKError(.canceledByUser)
      case .matched(let lease):
        return try webLogin(request, algorithm: relayAlgorithm, lease: lease)
      case .unleased:
        return nil
      }
    }

    /// A Web eID request can never fall through to the cached browser operation.
    private func webLogin(
      _ request: SignRequest,
      algorithm: RappOperationDriver.SignatureAlgorithm,
      lease: WebEidFreshPinLease
    ) throws -> Data {
      let der = SecCertificateCopyData(certificate) as Data
      let store = WebEidFreshPinLeaseStore.shared
      guard let auth = CertBundle(leafDER: der, issuerDER: nil, role: .authentication),
        auth.isCurrent(at: Date()), auth.keyProfile == profile,
        request.algorithm == WebEidCrypto.authParameters(for: profile).cardAlgorithm,
        let fingerprint = RappCertificateFingerprint(certificate: der),
        let login = store.claimRemoteLogin(
          lease: lease, digest: request.digest,
          certificate: der, profile: profile)
      else { throw TKError(.corruptedData) }

      let binding = RappWebEidBinding(
        origin: login.origin.value, certificate: fingerprint,
        nonceHash: login.nonceHash)
      let client = RappPersistentRequesterClient(
        policy: .offeredIdentity,
        pairing: pairing, webLogin: lease)
      let response = try client.perform(
        .webEidAuthentication(
          binding: binding,
          keyProfile: RappOperationDriver.KeyProfile(profile), algorithm: algorithm,
          digest: request.digest))
      guard case .signature(let raw) = response,
        let signature = request.verifiedRemoteSignature(raw, from: publicKey),
        store.writeReceipt(
          WebEidFreshPinReceipt(
            leaseID: lease.leaseID,
            signingDigest: request.digest, signature: signature,
            certificateSHA256: login.certificateSHA256))
      else { throw TKError(.corruptedData) }
      return signature
    }
  }
#endif
