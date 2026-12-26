// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappPersistentRequesterClient {
    internal func isSelected(_ operation: RappRequesterOperation) -> Bool {
      if let explicitPairing {
        guard let authentication, authentication.role == .authentication,
          authentication.isCurrent(at: Date()),
          (try? vault.selectedPairID()) == explicitPairing.pairID,
          (try? vault.activePairIDs())?.contains(explicitPairing.pairID) == true
        else { return false }
        switch operation {
        case .browserAuthentication(_, let profile, _, _):
          return webLogin == nil && profile.cardKeyProfile == authentication.keyProfile
        case .webEidAuthentication(let binding, let profile, _, _):
          guard profile.cardKeyProfile == authentication.keyProfile,
            binding.certificate == RappCertificateFingerprint(certificate: authentication.leafDER)
          else { return false }
        case .readAuthenticationCertificate, .readSignatureCertificate, .documentSigning:
          return false
        }
      }
      guard case .webEidAuthentication(_, _, _, let digest) = operation else {
        return webLogin == nil
      }
      guard let webLogin, explicitPairing != nil, webLogin.expiresAt > Date()
      else { return false }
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
