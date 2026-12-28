// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  @testable import CardCore
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct RemoteDocumentReaderTests {
    internal struct Offer {
      internal let pair: PersistentTokenPairing
      internal let leaf: CertBundle
      internal let fingerprint: RappCertificateFingerprint

      internal init() throws {
        try self.init(commonName: "Test Holder")
      }

      internal init(commonName: String) throws {
        var identifier = UUID().uuid
        let bytes = withUnsafeBytes(of: &identifier) { Data($0) }
        pair = try #require(PersistentTokenPairing(pairID: bytes))
        let der = try MockCardCertificate.makeCertificate(commonName: commonName)
        leaf = try #require(CertBundle(leafDER: der, issuerDER: nil, role: .authentication))
        fingerprint = try #require(RappCertificateFingerprint(certificate: der))
      }

      @MainActor
      internal func present(to registry: DocumentRegistry) {
        registry.confirmPhone(
          published: pair, authentication: leaf, session: pair, fingerprint: fingerprint)
      }
    }

    internal static func emptyRegistry() -> DocumentRegistry {
      let registry = DocumentRegistry()
      registry.observe([], slots: [:])
      return registry
    }

    @Test
    internal func aHandoffNamesOnePairAndAuthenticationLeaf() throws {
      let registry = Self.emptyRegistry()
      let offer = try Offer()
      offer.present(to: registry)
      let reader = try #require(registry.phone)
      let binding = try #require(
        RappHeldRequesterSession.CardBinding.observing(.present(offer.fingerprint), after: nil))
      let selection = try #require(RemoteDocumentReader.Selection(reader: reader, binding: binding))
      let other = try Offer()
      func accepts(_ pair: PersistentTokenPairing, _ leaf: RappCertificateFingerprint) throws
        -> Bool
      {
        let request = try #require(
          RappHeldSessionHandoff.Request(
            pairID: pair.pairID, fingerprint: leaf,
            keyProfile: RappOperationDriver.KeyProfile(offer.leaf.keyProfile),
            algorithm: .ecdsaSHA256, digest: Data("digest".utf8)))
        return selection.accepts(request)
      }
      #expect(try accepts(offer.pair, offer.fingerprint))
      #expect(try !accepts(other.pair, offer.fingerprint))
      let wrong = try #require(RappCertificateFingerprint(certificate: Data("replacement".utf8)))
      #expect(try !accepts(offer.pair, wrong))
      registry.retainPhone()
      let retained = try #require(registry.phone)
      #expect(RemoteDocumentReader.Selection(reader: retained, binding: binding) == nil)
      registry.withdrawPhone()
      offer.present(to: registry)
      let newReader = try #require(registry.phone)
      #expect(RemoteDocumentReader.Selection(reader: newReader, binding: binding) != selection)
    }

    #if os(iOS)
      @Test
      internal func aStoredPairingShowsNoPlaceholderWhileItReconnects() throws {
        let offer = try Offer()
        let waiting = RemoteCardModel(pairID: offer.pair.pairID, reader: nil, at: Date())
        #expect(
          waiting.row(connectedPairID: nil, expiredReconnect: nil, publication: .pending)
            == .connecting)
        let expired = offer.pair.pairID
        #expect(waiting.connectionWait(justPaired: expired) == PersistentTokenRegistry.redialWindow)
        let reconnect = waiting.connectionWait(justPaired: nil)
        #expect(reconnect < waiting.connectionWait(justPaired: expired))
        #expect(
          waiting.row(connectedPairID: nil, expiredReconnect: expired, publication: .pending)
            == .unnamed)
        let other = try Offer()
        let next = RemoteCardModel(pairID: other.pair.pairID, reader: nil, at: Date())
        #expect(
          next.row(connectedPairID: nil, expiredReconnect: expired, publication: .pending)
            == .connecting)
        let unpaired = RemoteCardModel(pairID: nil, reader: nil, at: Date())
        #expect(
          unpaired.row(connectedPairID: nil, expiredReconnect: nil, publication: .pending)
            == .unnamed)
      }

      @Test
      internal func aConnectedScannerNeedsNeitherANameNorAnotherPairing() throws {
        let pair = try Offer().pair.pairID
        let other = try Offer().pair.pairID
        let model = RemoteCardModel(pairID: pair, reader: nil, at: Date())
        #expect(
          model.row(connectedPairID: pair, expiredReconnect: nil, publication: .pending)
            == .connected)
        #expect(
          model.row(connectedPairID: pair, expiredReconnect: pair, publication: .pending)
            == .connected)
        #expect(
          model.row(connectedPairID: other, expiredReconnect: nil, publication: .pending)
            == .connecting)
        #expect(
          model.row(connectedPairID: pair, expiredReconnect: pair, publication: .rejected)
            == .replace)
        #expect(
          model.row(connectedPairID: pair, expiredReconnect: pair, publication: .restart)
            == .reopen)
        #expect(
          model.row(connectedPairID: nil, expiredReconnect: pair, publication: .restart)
            == .unnamed)
      }

      @Test(arguments: ["", "  "])
      internal func aBlankNameAllowsReplacingTheLivePairing(_ name: String) throws {
        let registry = Self.emptyRegistry()
        let offer = try Offer(commonName: name)
        offer.present(to: registry)
        let model = RemoteCardModel(pairID: offer.pair.pairID, reader: registry.phone, at: Date())
        #expect(model.pairing == offer.pair)
        #expect(model.holder == nil)
        #expect(
          model.row(
            connectedPairID: offer.pair.pairID, expiredReconnect: nil, publication: .pending)
            == .replace)
        #expect(
          model.row(connectedPairID: nil, expiredReconnect: nil, publication: .pending)
            == .unnamed)
      }

      @Test(arguments: ["ESTEID2018", "ESTEID2025", "ESTEID2025 test", "Other"])
      internal func pairedSafariGuideFollowsOnlyTheLiveEstonianOffer(_ issuer: String) throws {
        let registry = Self.emptyRegistry()
        // The synthetic certificate is self-issued, so its CN is also the issuer CN.
        let offer = try Offer(commonName: issuer)
        offer.present(to: registry)
        func showsGuide(
          _ state: SafariWebEidExtensionStatus.State, demo: Bool = false
        ) -> Bool {
          let model = RemoteCardModel(pairID: offer.pair.pairID, reader: registry.phone, at: Date())
          return SafariWebEidExtensionStatus.shouldShowGuide(
            isDemoMode: demo, hasLocalIdentity: false, isEstonianCard: false,
            pairedCard: model, extensionState: state)
        }
        #expect(showsGuide(.disabled) == (issuer == "ESTEID2018" || issuer == "ESTEID2025"))
        #expect(!showsGuide(.disabled, demo: true))
        #expect(!showsGuide(.enabled))
        #expect(!showsGuide(.unknown))
        registry.retainPhone()
        #expect(!showsGuide(.disabled))
        registry.withdrawPhone()
        #expect(!showsGuide(.disabled))
      }

      @Test
      internal func theScreenUsesOnlyTheOfferedPairing() throws {
        let registry = Self.emptyRegistry()
        let offer = try Offer()
        offer.present(to: registry)
        let other = try Offer()
        let stale = RemoteCardModel(pairID: other.pair.pairID, reader: registry.phone, at: Date())
        #expect(stale.hasPair && stale.identity == nil)
        #expect(
          stale.row(connectedPairID: nil, expiredReconnect: nil, publication: .pending)
            == .connecting)
        let matched = RemoteCardModel(pairID: offer.pair.pairID, reader: registry.phone, at: Date())
        #expect(matched.identity?.readiness.canAuthenticate == true)
        let holder = try #require(matched.holder)
        #expect(
          matched.row(connectedPairID: nil, expiredReconnect: nil, publication: .pending)
            == .holder(holder, offer.pair))
        registry.retainPhone()
        let held = RemoteCardModel(pairID: offer.pair.pairID, reader: registry.phone, at: Date())
        #expect(held.identity?.readiness.canAuthenticate == false)
        #expect(held.identity?.documentID == matched.identity?.documentID)
      }
    #endif

    @Test
    internal func graceKeepsTheIdentityButNoOperation() throws {
      let registry = Self.emptyRegistry()
      let offer = try Offer()
      offer.present(to: registry)
      let first = try #require(registry.documents.values.first)
      #expect(first.localSources.isEmpty)
      #expect(first.remoteSources.count == 1)
      #expect(first.kind == .remoteAuthentication)
      #expect(first.readiness.canAuthenticate)
      #expect(!first.readiness.canSign)
      #expect(!first.readiness.canActivate)
      #expect(!first.capabilities.canManagePins)
      #expect(first.certificates?.auth == offer.leaf)
      #expect(registry.reader.retries(for: first.documentID) == nil)
      #expect(registry.candidate(for: first.documentID) == nil)
      registry.retainPhone()
      registry.retainPhone()
      let retained = try #require(registry.documents[first.documentID])
      #expect(retained.certificates == first.certificates)
      #expect(!retained.readiness.canAuthenticate)
      offer.present(to: registry)
      #expect(registry.documents[first.documentID] == first)
      registry.withdrawPhone()
      #expect(registry.documents.isEmpty)
      offer.present(to: registry)
      #expect(registry.documents[first.documentID] == nil)
    }

    @Test
    internal func mismatchedSessionsAndCertificatesCannotConfirm() throws {
      let registry = Self.emptyRegistry()
      let offer = try Offer()
      let other = try Offer()
      offer.present(to: registry)
      registry.confirmPhone(
        published: offer.pair, authentication: offer.leaf,
        session: other.pair, fingerprint: offer.fingerprint)
      #expect(registry.documents.isEmpty)
      registry.confirmPhone(
        published: offer.pair, authentication: offer.leaf,
        session: offer.pair, fingerprint: other.fingerprint)
      #expect(registry.documents.isEmpty)
      var reader = try #require(
        RemoteDocumentReader(pairing: offer.pair, authentication: offer.leaf))
      let confirmed = reader.confirm(
        session: offer.pair, fingerprint: offer.fingerprint, at: .distantFuture)
      #expect(!confirmed)
      #expect(reader.identity(at: Date())?.readiness.canAuthenticate == false)
    }

    @Test
    internal func aHeldOfferRequiresACurrentLeafAtBothBoundaries() throws {
      let offer = try Offer()
      var reader = try #require(
        RemoteDocumentReader(pairing: offer.pair, authentication: offer.leaf))
      let window = offer.leaf.validity
      let early = reader.confirm(
        session: offer.pair, fingerprint: offer.fingerprint,
        at: window.lowerBound.addingTimeInterval(-1))
      #expect(!early)
      let current = reader.confirm(
        session: offer.pair, fingerprint: offer.fingerprint, at: window.lowerBound)
      #expect(current)
      #expect(reader.identity(at: window.upperBound)?.readiness.canAuthenticate == true)
      let expired = window.upperBound.addingTimeInterval(1)
      #expect(reader.identity(at: expired)?.readiness.canAuthenticate == false)
    }

    @Test
    internal func localArrivalWithdrawsEvenARetainedPhone() throws {
      let registry = Self.emptyRegistry()
      let offer = try Offer()
      offer.present(to: registry)
      registry.retainPhone()
      let local = DocumentRegistryTests.antenna("First")
      registry.replace([local])
      offer.present(to: registry)
      #expect(Set(registry.documents.keys) == [local.documentID])
      registry.replace([])
      #expect(registry.documents.isEmpty)
    }
  }
#endif
