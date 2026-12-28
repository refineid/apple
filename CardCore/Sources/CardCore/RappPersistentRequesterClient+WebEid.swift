// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappPersistentRequesterClient {
    internal func isSelected(_ operation: RappRequesterOperation) -> Bool {
      guard let explicitPairing else { return operation == .readAuthenticationCertificate }
      guard let authentication, authentication.role == .authentication,
        authentication.isCurrent(at: Date()),
        (try? vault.selectedPairID()) == explicitPairing.pairID,
        (try? vault.activePairIDs())?.contains(explicitPairing.pairID) == true
      else { return false }
      switch operation {
      case .browserAuthentication(_, let profile, _, _):
        return webLogin == nil && profile.cardKeyProfile == authentication.keyProfile
      case .webEidAuthentication(let binding, let profile, _, let digest):
        guard profile.cardKeyProfile == authentication.keyProfile,
          binding.certificate == RappCertificateFingerprint(certificate: authentication.leafDER),
          let webLogin, webLogin.expiresAt > Date()
        else { return false }
        return matches(webLogin, digest: digest)
      case .readAuthenticationCertificate, .readSignatureCertificate, .readTravel, .documentSigning:
        return false
      }
    }

    private func matches(_ webLogin: WebEidFreshPinLease, digest: Data) -> Bool {
      let snapshot = WebEidFreshPinLeaseStore.shared.inspectLeases(matchingDigest: digest)
      return WebEidTokenSignPolicy.evaluate(snapshot: snapshot) == .matched(webLogin)
    }

    /// Safari can cancel from another process while the custodian shows its prompt.
    internal func observeWebLogin(_ operation: RappRequesterOperation) -> Task<Void, Never>? {
      guard webLogin != nil else { return nil }
      let intervalMilliseconds = 100
      return Task.detached { [weak self] in
        while !Task.isCancelled {
          do { try await Task.sleep(for: .milliseconds(intervalMilliseconds)) } catch { return }
          guard let self, state.withLock({ $0.outcome == nil }) else { return }
          if !isSelected(operation) {
            settle(.failure(.terminal(.userCancelled)))
            return
          }
        }
      }
    }
  }
#endif
