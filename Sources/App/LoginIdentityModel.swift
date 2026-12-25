// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import CryptoTokenKit
  import os.log
  import RappRequester
  import SwiftUI

  /// Whether the system has a RefineID login identity to offer right now.
  ///
  /// Identity availability comes exclusively from token events; this model
  /// never polls the card. The earlier failure mode was an event-engine bug
  /// that repeatedly rebuilt watchers and queried state, continuously
  /// contending with `ctkd` until Safari authentication stalled. A separate
  /// health model may perform one bounded retry-counter probe after a ready
  /// event, but neither model loops while waiting for a card.
  ///
  /// `TKTokenWatcher` reports what `ctkd` has already published, so the
  /// availability answer stays live: a card arriving or leaving moves it
  /// without polling or anyone pressing refresh.
  @MainActor
  @Observable
  internal final class LoginIdentityModel {
    #if DEBUG
      /// Watcher outcomes, in development builds only.
      ///
      /// Counts and booleans, never an identifier. A production
      /// build writes no diagnostics.
      private static let log = Logger(
        subsystem: "fi.refineid.ReFineID", category: "login-identity"
      )
    #endif

    /// The one instance, built once for the process.
    ///
    /// Not a `@State` default. SwiftUI evaluates a `@State` default
    /// expression on every `init` of the view that declares it -
    /// which is every re-render - and keeps only the first. Building
    /// this model there meant every re-render ran a keychain query
    /// and installed another `TKTokenWatcher` handler, and those
    /// handlers fired refreshes that caused more re-renders. Measured
    /// on 2026-08-04 at about nine hundred keychain queries a second,
    /// which starved `ctkd` and blocked other applications' card use:
    /// Adobe Acrobat hung for thirty-five seconds inside
    /// CryptoTokenKit waiting for a session this app was crowding
    /// out.
    internal static let shared = LoginIdentityModel()

    /// Watches publication and removal.
    ///
    /// No card I/O of any kind.
    private let watcher = TKTokenWatcher()

    /// Token ids already given a removal handler, so each is asked once.
    private var observed: Set<String> = []

    private var listedIdentities: Set<String> = []

    /// Only a live publication can contribute a local holder or identity.
    internal var ownedTokenIDs: Set<String> {
      let remote = listedIdentities.filter(PersistentTokenIdentity.owns(tokenIdentifier:))
      return remote.union(DocumentRegistry.shared.publishedIDs)
    }

    internal var isReady: Bool { !ownedTokenIDs.isEmpty }

    /// Counts the refreshes, so a row that keys on it re-reads what
    /// it shows whenever the token listing moves - a re-mint after a
    /// driver update changes what a name read answers without ever
    /// changing `isReady`.
    internal private(set) var generation = 0

    internal private(set) var activationSlots: Set<String> = []

    /// Setup events never contribute to identity readiness.
    internal private(set) var driverAsks: [ScopedDriverAsk] = []

    internal var publishedSlotNames: Set<String> {
      DocumentRegistry.shared.publishedSlots
    }

    internal init() {
      watcher.setInsertionHandler(Self.insertionHandler(for: self))
      refresh()
    }

    /// Combines publication with whether a card or a paired holder is
    /// actually here.
    ///
    /// A leftover token from an earlier run is not a person on this
    /// window.
    nonisolated internal static func resolved(
      tokenPublished: Bool,
      cardPresent: Bool,
      holderAdvertising: Bool,
      hasBorrowedCertificate: Bool
    ) -> IdentityAvailability {
      let hasLiveSource = cardPresent || holderAdvertising
      let hasIdentity = tokenPublished || hasBorrowedCertificate
      if hasLiveSource, hasIdentity {
        return .ready
      }
      if hasLiveSource {
        return .cardWithoutIdentity
      }
      return .noCard
    }

    /// Builds a `ctkd` callback with no inherited main-actor isolation.
    ///
    /// `TKTokenWatcher` invokes this on its own XPC queue. Constructing
    /// the block inside this main-actor type makes Swift trap before the
    /// body can hop to the intended actor.
    nonisolated private static func insertionHandler(
      for model: LoginIdentityModel
    ) -> @Sendable (String) -> Void {
      { [weak model] _ in
        Task { @MainActor [weak model] in
          model?.refresh()
        }
      }
    }

    /// The same, for a token going away.
    nonisolated private static func removalHandler(
      for model: LoginIdentityModel
    ) -> @Sendable (String) -> Void {
      { [weak model] removed in
        Task { @MainActor [weak model] in
          DocumentRegistry.shared.removed(tokenID: removed)
          model?.observed.remove(removed)
          model?.refresh()
        }
      }
    }

    /// Re-reads what is published and keeps watching what is there.
    ///
    /// The model's own watcher is the source: it is connected and
    /// event-fed, so its listing is current at every call. A watcher
    /// built fresh for the question answers empty until its connection
    /// comes up - which at launch, with the card already in the
    /// reader, is exactly when the question is asked.
    internal func refresh() {
      CardPresence.shared.reconcileReaderInsertions()
      let listed = watcher.tokenIDs
      activationSlots = Set(
        listed.filter(CardTokenNamespace.owns(tokenIdentifier:))
          .compactMap(ActivationTokenIdentity.slotName(tokenID:)))
      let owned = listed.filter { identifier in
        #if !REFINEID_REMOTE_CARD
          if PersistentTokenIdentity.owns(tokenIdentifier: identifier) { return false }
        #endif
        return PersistentTokenIdentity.owns(tokenIdentifier: identifier)
          || CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: identifier)
      }
      let events = listed.compactMap { identifier -> ScopedDriverAsk? in
        guard identifier.hasPrefix(CardTokenNamespace.tokenPrefix) else { return nil }
        return ScopedDriverAsk(
          tokenID: identifier, slotName: watcher.tokenInfo(forTokenID: identifier)?.slotName)
      }
      if events != driverAsks {
        driverAsks = events
        DocumentRegistry.shared.receive(events)
      }
      let nextOwned = Set(owned)
      if nextOwned != listedIdentities {
        generation += 1
        listedIdentities = nextOwned
      }
      DocumentRegistry.shared.publish(
        owned.compactMap { identifier in
          guard CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: identifier),
            let name = watcher.tokenInfo(forTokenID: identifier)?.slotName
          else { return nil }
          return PublishedCardSlot(tokenID: identifier, slotName: name)
        })
      #if DEBUG
        Self.log.info(
          "refresh: \(listed.count) listed, ready \(self.isReady)"
        )
      #endif
      for identifier in listed
      where CardTokenNamespace.owns(tokenIdentifier: identifier)
        || owned.contains(identifier)
      {
        guard observed.insert(identifier).inserted else { continue }
        watcher.addRemovalHandler(Self.removalHandler(for: self), forTokenID: identifier)
      }
    }
  }

#endif
