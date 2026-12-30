// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  import CardCore
  import CryptoTokenKit
  import Foundation

  /// Registering the live card so the system can ask for it later.
  ///
  /// Kept with the card in the slot: `registerSmartCard` accepts only a
  /// token created for a live slot, so a registration attempted after
  /// the hold ends finds nothing to register.
  extension CardPriming {
    /// Shown under Apple's own "Ready to Scan" title whenever the system
    /// later asks for this card.
    ///
    /// The title already says an action is wanted, so this only names the
    /// card.
    internal static let registrationPrompt = String(
      localized: "Hold your identity card against the top back of the iPhone and keep it still.")

    /// How many times registration is attempted while the card is live.
    ///
    /// The attempts are immediate and back to back: they separate a
    /// transient miss, where one succeeds, from a deterministic
    /// precondition failure, where they all fail the same way. Waiting
    /// between them would only spend the hold.
    internal static let registrationAttemptLimit: Int = 3

    /// How many times the token watcher is asked whether `ctkd` has
    /// published the token for this card yet.
    internal static let tokenPollLimit: Int = 40

    /// Wait between two looks at the token watcher.
    internal static let tokenPollInterval: Duration = .milliseconds(100)

    /// Recheck both the selected record and the system registration before success.
    internal static func remainsRegistered(
      _ registration: PrimeStore.Registration, instance: TokenInstanceID, field: UUID
    ) -> Bool {
      CardStateReset.registrationLock.withLock { owner in
        owner == field && !Task.isCancelled && PrimeStore.registrationID == field
          && registration.isCurrent && isRegistered(instance)
      }
    }

    /// Recognition can keep an existing token but must never publish a new one.
    internal static func isRegistered(_ instance: TokenInstanceID) -> Bool {
      let token = CardTokenNamespace.tokenIdentifier(for: instance)
      return TKSmartCardTokenRegistrationManager.default.registeredSmartCardTokens.contains(token)
    }

    /// Registers the live card so the system can ask for it later.
    internal static func register(
      instance: TokenInstanceID,
      session: NearFieldCardSession
    ) async -> Bool {
      await MainActor.run { HolderCardServing.availabilityChanged() }
      let manager = TKSmartCardTokenRegistrationManager.default
      let tokenID = await Self.tokenID(for: instance, session: session)
      guard !Task.isCancelled, PrimeStore.registrationApproved(session.fieldID) else {
        return false
      }
      if manager.registeredSmartCardTokens.contains(tokenID) {
        return true
      }
      for _ in 1...Self.registrationAttemptLimit {
        guard session.holdsValidCard, !Task.isCancelled,
          PrimeStore.registrationApproved(session.fieldID)
        else {
          return false
        }
        do {
          return try CardStateReset.registrationLock.withLockUnchecked { owner in
            guard owner == session.fieldID, PrimeStore.registrationApproved(session.fieldID)
            else { return false }
            try manager.registerSmartCard(
              tokenID: tokenID, promptMessage: Self.registrationPrompt)
            return true
          }
        } catch {
          // CryptoTokenKit may publish while the throwing call unwinds;
          // already registered is also success for this idempotent action.
          if manager.registeredSmartCardTokens.contains(tokenID) {
            return true
          }
        }
      }
      return false
    }

    /// The token id to register, preferring the one the system already
    /// publishes for this card.
    ///
    /// `ctkd` mints the token from the prime store moments after the
    /// prime is written, so the watcher is asked a few times before the
    /// id is constructed from the class id instead. The constructed form
    /// is the same string the system uses, so it registers the same
    /// token; it just cannot be confirmed first.
    internal static func tokenID(
      for instance: TokenInstanceID,
      session: NearFieldCardSession
    ) async -> String {
      let watcher = TKTokenWatcher()
      let expected = CardTokenNamespace.tokenIdentifier(for: instance)
      for _ in 1...Self.tokenPollLimit {
        if let published = watcher.tokenIDs.first(where: { tokenID in tokenID == expected }) {
          return published
        }
        guard session.holdsValidCard else { break }
        try? await Task.sleep(for: Self.tokenPollInterval)
      }
      return expected
    }
  }

#endif
