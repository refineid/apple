// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(macOS)

  import CardCore
  import CryptoKit
  import Foundation
  import Security
  import Testing

  @testable import RefineIDTestHost

  extension SharedCertificateCacheTests {
    /// Tests for the dynamic in-memory ChainMaterialCache and IssuerCertificate fallback.
    @Suite(.serialized)
    internal struct IssuerCertificateTests {
      @Test
      internal func trustedRootMatchesRegisteredCertificates() throws {
        let cache = ChainMaterialCache()
        defer { cache.reset() }

        let rootSigner = try SignerCertificateFixtures.makeSigner(
          for: .rsaSha256,
          certificateProfile: .certificateAuthority
        )
        let rootFp = Data(SHA256.hash(data: rootSigner.certificate))

        let untrusted = Data(repeating: 0x42, count: 32)
        #expect(!cache.isCachedRoot(fingerprint: untrusted))
        #expect(!cache.isCachedRoot(fingerprint: rootFp))

        cache.registerRoot(rootSigner.certificate)
        #expect(cache.isCachedRoot(fingerprint: rootFp))
      }

      @Test
      internal func dynamicRegistrationAndMatching() throws {
        let cache = ChainMaterialCache()
        defer { cache.reset() }

        let caSigner = try SignerCertificateFixtures.makeSigner(
          for: .rsaSha256,
          certificateProfile: .certificateAuthority
        )
        let caFacts = try #require(CertificateFacts(der: caSigner.certificate))

        let leaf = try SignerCertificateFixtures.makeSigner(
          for: .rsaSha256,
          issuerName: caFacts.subjectName
        )

        #expect(cache.der(matching: leaf.certificate) == nil)

        cache.register(caSigner.certificate)
        #expect(cache.intermediateCertificate == caSigner.certificate)

        let matched = try #require(cache.der(matching: leaf.certificate))
        #expect(matched == caSigner.certificate)

        let rootSigner = try SignerCertificateFixtures.makeSigner(
          for: .rsaSha256,
          certificateProfile: .certificateAuthority
        )
        cache.registerRoot(rootSigner.certificate)
        #expect(cache.rootCertificate == rootSigner.certificate)

        let rootFp = Data(SHA256.hash(data: rootSigner.certificate))
        #expect(cache.containsFingerprint(rootFp))
        #expect(cache.isCachedRoot(fingerprint: rootFp))

        ChainMaterialCache.shared.register(caSigner.certificate)
        defer { ChainMaterialCache.shared.reset() }
        let issuerMatch = IssuerCertificate.der(matching: leaf.certificate)
        #expect(issuerMatch == caSigner.certificate)
      }

      @Test
      internal func cardCachedIssuerWithoutTrustedListMatchDoesNotAnchor() throws {
        let fixture = try CollectorRevocationFixtures.make()
        ChainMaterialCache.shared.reset()
        ChainMaterialCache.shared.register(fixture.issuerCertificate)
        defer { ChainMaterialCache.shared.reset() }

        // Card-cached EF.4336 alone must never anchor the document signer.
        let withoutTrustedList = ValidationMaterialCollector.signerAnchors(
          for: fixture.documentSignerCertificate,
          trustedListAnchors: nil,
          at: fixture.currentTime
        )
        #expect(withoutTrustedList.isEmpty)
        #expect(
          SignatureLevelPolicy.longTermOnly.signerRefusal(anchors: withoutTrustedList)
            == .trustAnchorUnavailable
        )

        // The same signer anchors once the EU Trusted List lists its issuing CA.
        let anchor = try #require(
          TrustAnchor(
            certificate: fixture.issuerCertificate,
            role: .certificateIssuing,
            granted: [.unbounded]
          )
        )
        let trustAnchors = TrustAnchors(
          anchors: [anchor],
          fetchedAt: fixture.currentTime,
          listsValidUntil: nil
        )
        let withTrustedList = ValidationMaterialCollector.signerAnchors(
          for: fixture.documentSignerCertificate,
          trustedListAnchors: trustAnchors,
          at: fixture.currentTime
        )
        #expect(withTrustedList == [fixture.issuerCertificate])
        #expect(SignatureLevelPolicy.longTermOnly.signerRefusal(anchors: withTrustedList) == nil)
      }
    }

  }

#endif
