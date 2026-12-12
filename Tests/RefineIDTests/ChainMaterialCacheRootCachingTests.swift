// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(macOS)

  import Foundation
  import Testing

  @testable import CardCore

  /// Counts how often the card is asked for a certificate.
  private final class CardReads {
    var calls = 0

    func answer(_ certificate: Data?) -> Data? {
      calls += 1
      return certificate
    }
  }

  extension SharedCertificateCacheTests {
    /// Learning a card's root once and keeping it until it expires.
    @Suite(.serialized)
    internal struct ChainMaterialCacheRootCachingTests {
      @Test
      internal func cardRootIsCachedInMemoryOnlyAndNeverPersistedAcrossRestarts() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        let issuerReads = CardReads()
        let rootReads = CardReads()

        let issuer = cache.issuer(
          for: chain.leaf,
          cardIssuer: { issuerReads.answer(chain.issuing) },
          cardRoot: { rootReads.answer(chain.root) })

        #expect(issuer == chain.issuing)
        #expect(issuerReads.calls == 1)
        #expect(rootReads.calls == 1)
        #expect(cache.rootCertificate == chain.root)
        #expect(TestCredentialEnvironment.allTrustedCas().isEmpty)

        let restarted = ChainMaterialCache()
        let again = restarted.issuer(
          for: chain.leaf,
          cardIssuer: { issuerReads.answer(chain.issuing) },
          cardRoot: { rootReads.answer(chain.root) })

        #expect(again == chain.issuing)
        #expect(issuerReads.calls == 2)
        #expect(rootReads.calls == 2)
      }

      @Test
      internal func rootIsNotReadWhenACachedRootIssuedTheIssuingCa() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        let seeded = CardReads()
        cache.cacheRoot(above: chain.issuing, cardRoot: { seeded.answer(chain.root) })
        let rootReads = CardReads()

        cache.cacheRoot(above: chain.issuing, cardRoot: { rootReads.answer(chain.root) })

        #expect(seeded.calls == 1)
        #expect(rootReads.calls == 0)
      }

      @Test
      internal func rootThatDidNotIssueTheIssuingCaIsNotAdmitted() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        let rootReads = CardReads()

        cache.cacheRoot(above: chain.issuing, cardRoot: { rootReads.answer(chain.impostorRoot) })

        #expect(rootReads.calls == 1)
        #expect(cache.rootCertificate == nil)
        #expect(
          TestCredentialEnvironment.readTrustedCa(
            account: ChainMaterialCache.account(for: chain.impostorRoot)) == nil)
      }

      @Test
      internal func expiredRootFromTheCardIsNotAdmitted() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        let rootReads = CardReads()

        cache.cacheRoot(above: chain.issuing, cardRoot: { rootReads.answer(chain.expiredRoot) })

        #expect(rootReads.calls == 1)
        #expect(cache.rootCertificate == nil)
        #expect(
          TestCredentialEnvironment.readTrustedCa(
            account: ChainMaterialCache.account(for: chain.expiredRoot)) == nil)
      }

      @Test
      internal func expiredRootIsDroppedAndTheCardRootLearnedAgain() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let expiredAccount = ChainMaterialCache.account(for: chain.expiredRoot)
        TestCredentialEnvironment.storeTrustedCa(chain.expiredRoot, account: expiredAccount)
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        let rootReads = CardReads()

        #expect(TestCredentialEnvironment.readTrustedCa(account: expiredAccount) == nil)
        cache.cacheRoot(above: chain.issuing, cardRoot: { rootReads.answer(chain.root) })

        #expect(rootReads.calls == 1)
        #expect(cache.rootCertificate == chain.root)
      }

      @Test
      internal func rootExpiringWhileHeldIsDroppedBeforeTheNextLookup() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        cache.registerRoot(chain.expiredRoot)
        let rootReads = CardReads()

        cache.cacheRoot(above: chain.issuing, cardRoot: { rootReads.answer(chain.root) })

        #expect(rootReads.calls == 1)
        #expect(cache.rootCertificate == chain.root)
        #expect(!cache.allCertificates.contains(chain.expiredRoot))
      }

      @Test
      internal func unexpiredRootIsHeldInMemoryOnlyAndNotPersistedAcrossRestarts() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let cache = ChainMaterialCache()
        defer { cache.reset() }
        cache.cacheRoot(above: chain.issuing, cardRoot: { chain.root })
        #expect(cache.rootCertificate == chain.root)
        #expect(TestCredentialEnvironment.allTrustedCas().isEmpty)

        let restarted = ChainMaterialCache()
        restarted.dropExpired(at: Date())

        #expect(restarted.rootCertificate == nil)
      }
    }
  }

#endif
