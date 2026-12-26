// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  extension RappPersistentRequesterClient {
    internal func webLoginIsCurrent() -> Bool {
      guard case .webEidAuthentication(_, _, _, let digest) = operation else {
        return webLogin == nil
      }
      guard let webLogin, let explicitPairing, webLogin.expiresAt > Date(),
        (try? vault.selectedPairID()) == explicitPairing.pairID
      else { return false }
      let snapshot = WebEidFreshPinLeaseStore.shared.inspectLeases(matchingDigest: digest)
      return WebEidTokenSignPolicy.evaluate(snapshot: snapshot) == .matched(webLogin)
    }

    /// Safari can cancel from another process while the custodian shows its prompt.
    internal func observeWebLogin() -> Task<Void, Never>? {
      guard webLogin != nil else { return nil }
      let intervalMilliseconds = 100
      return Task { [weak self] in
        while !Task.isCancelled {
          do { try await Task.sleep(for: .milliseconds(intervalMilliseconds)) } catch { return }
          guard let self, !state.withLock({ $0.completed }) else { return }
          if !webLoginIsCurrent() {
            finish(error: .terminal(.userCancelled))
            await state.withLock { $0.coordinator }?.close()
            return
          }
        }
      }
    }

    internal func remainingLifetime() -> UInt64? {
      let maximum = policy.maximumOperationLifetimeMilliseconds
      guard let webLogin else { return maximum }
      let remaining = webLogin.expiresAt.timeIntervalSinceNow * WebEidValues.millisecondsPerSecond
      guard remaining >= 1 else { return nil }
      return UInt64(min(Double(maximum), remaining))
    }
  }
#endif
