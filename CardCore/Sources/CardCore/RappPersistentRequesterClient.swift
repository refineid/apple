// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import os
  import RappEngine

  /// Synchronous CryptoTokenKit boundary.
  ///
  /// The containing app can be suspended
  /// on iPad, so the extension owns one stream session for one operation.
  public final class RappPersistentRequesterClient: Sendable {
    internal struct State: Sendable {
      internal var started = false
      internal private(set) var confirmed: RappHeldRequesterSession.CardBinding?
      internal var session: RappHeldRequesterSession?
      internal var outcome: Result<RappRequesterResponse, RappRequesterClientError>?

      /// A cold custodian can report absence while reading its first leaf.
      internal mutating func observe(_ binding: RappHeldRequesterSession.CardBinding?) -> Bool {
        if let confirmed { return confirmed == binding }
        confirmed = binding
        return true
      }
    }

    internal let policy: RappRequesterPolicy
    internal let explicitPairing: PersistentTokenPairing?
    internal let authentication: CertBundle?
    internal let vault: RappDeviceVault
    internal let webLogin: WebEidFreshPinLease?
    internal let state = OSAllocatedUnfairLock(initialState: State())
    private let completed = DispatchSemaphore(value: 0)

    /// Both browser paths must name the leaf and the pairing that published it.
    public init(
      pairing: PersistentTokenPairing,
      authentication: CertBundle,
      vault: RappDeviceVault = RappDeviceVault(),
      webLogin: WebEidFreshPinLease? = nil
    ) {
      self.webLogin = webLogin
      policy = .offeredIdentity
      explicitPairing = pairing
      self.authentication = authentication
      self.vault = vault
    }

    /// Only certificate discovery can run without a published identity.
    private init() {
      webLogin = nil
      policy = .interactive
      explicitPairing = nil
      authentication = nil
      vault = RappDeviceVault()
    }

    /// Reads the selected phone's current authentication identity for diagnostics.
    public static func readIdentity() throws -> (
      pairing: PersistentTokenPairing, authentication: CertBundle
    ) {
      let client = Self()
      guard
        case .authenticationCertificate(let der) = try client.perform(
          .readAuthenticationCertificate),
        let leaf = CertBundle(leafDER: der, issuerDER: nil, role: .authentication),
        let binding = client.state.withLock({ $0.confirmed }), binding.confirms(leaf, at: Date()),
        let session = client.state.withLock({ $0.session }),
        let pairing = PersistentTokenPairing(pairID: session.pairID),
        (try? client.vault.selectedPairID()) == pairing.pairID
      else { throw RappRequesterClientError.protocolFailure }
      return (pairing, leaf)
    }

    /// The most recently made pairing, which is the one to use when the
    /// holder has not chosen among several.
    private static func newestPairID(in vault: RappDeviceVault) async throws -> Data? {
      try await RappPairCatalog(vault: vault)
        .activePairs()
        .max { $0.createdAtMilliseconds < $1.createdAtMilliseconds }?
        .pairID
    }

    /// Runs once, with one deadline shared by discovery and execution.
    public func perform(_ operation: RappRequesterOperation) throws -> RappRequesterResponse {
      let accepted = state.withLock { state -> Bool in
        guard !state.started else { return false }
        state.started = true
        return true
      }
      guard accepted, isSelected(operation) else { throw RappRequesterClientError.protocolFailure }
      let expires = Date().addingTimeInterval(policy.synchronousWaitTimeout)
      let deadline = min(expires, webLogin?.expiresAt ?? expires)
      let work = Task.detached { [self] in
        do {
          settle(.success(try await exchange(operation, until: deadline)))
        } catch let error as RappRequesterClientError {
          settle(.failure(error))
        } catch RappHeldRequesterSession.OperationError.terminal(let reason) {
          settle(.failure(.terminal(reason)))
        } catch RappHeldRequesterSession.OperationError.unexpectedResult {
          settle(.failure(.unexpectedResult))
        } catch {
          settle(.failure(.transport))
        }
      }
      let watcher = observeWebLogin(operation)
      defer {
        watcher?.cancel()
        work.cancel()
        state.withLock { $0.session }?.close()
      }
      if completed.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .timedOut {
        settle(.failure(.timedOut))
        throw RappRequesterClientError.timedOut
      }
      guard let result = state.withLock({ $0.outcome }) else {
        throw RappRequesterClientError.transport
      }
      let response = try result.get()
      guard Date() < deadline, isSelected(operation) else {
        throw RappRequesterClientError.terminal(.userCancelled)
      }
      return response
    }

    internal func settle(_ outcome: Result<RappRequesterResponse, RappRequesterClientError>) {
      let signal = state.withLock { held -> Bool in
        guard held.outcome == nil else { return false }
        held.outcome = outcome
        return true
      }
      if signal { completed.signal() }
    }

    /// The pairing this request runs over, selecting the newest when
    /// several are held and none is chosen.
    ///
    /// Several pairings and none chosen is what a device holds after it
    /// has been paired more than once, and the one the holder made last is
    /// the one they made to use. Refusing here asked for a fresh code the
    /// holder had already scanned.
    internal func resolvedPairID() async throws -> Data? {
      if let explicitPairing {
        return explicitPairing.pairID
      }
      let pairIDs = try vault.activePairIDs()
      guard !pairIDs.isEmpty else { return nil }
      if let selected = try vault.selectedPairID() {
        guard pairIDs.contains(selected) else {
          try vault.clearSelectedPair()
          return nil
        }
        return selected
      }
      if let newest = try await Self.newestPairID(in: vault) {
        try vault.selectPair(pairID: newest)
        return newest
      }
      return nil
    }

    /// The pair record this request runs over, loaded from the vault.
    internal func resolvedPair() async throws -> RappPairRecord? {
      guard let pairID = try await resolvedPairID() else { return nil }
      return try RappPairRecord.loadFromVault(pairId: pairID, vault: vault)
    }
  }
#endif
