// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD
  import CardCore
  import CryptoTokenKit
  import Foundation
  import Testing

  @testable import RefineIDTestHost

  internal struct BrowserIssuerTests {
    @Test
    internal func presentsOnlyTheCurrentIntermediateForThisLeaf() throws {
      let chain = try CardAuthorityChainFixtures.make()
      let other = try CardAuthorityChainFixtures.make()
      let now = Date()
      let item = try #require(BrowserIssuer.item(chain.issuing, for: chain.leaf, at: now))
      #expect(item.data == chain.issuing)
      #expect((item.objectID as? String) == CardTokenNamespace.issuerCertificateObjectID)
      #expect((item.objectID as? String) != PersistentTokenIdentity.certificateObjectID)
      for rejected in [other.issuing, chain.root, chain.leaf, chain.issuing + Data([0])] {
        #expect(BrowserIssuer.item(rejected, for: chain.leaf, at: now) == nil)
      }
      #expect(BrowserIssuer.item(chain.issuing, for: chain.leaf, at: .distantFuture) == nil)
      #expect(BrowserIssuer.item(chain.root, for: chain.issuing, at: now) == nil)
    }

    @Test
    internal func phoneCannotChooseTheFetchDestination() {
      let rsa = "http://proxy.fineid.fi/ca/dvvtp5rc.crt"
      let elliptic = "http://proxy.fineid.fi/ca/dvvtp5ec.crt"
      let unknown = ["https://ca.example/issuer.der", rsa + "?extra", rsa + "/next"]
      #expect(BrowserIssuer.endpoint(for: unknown) == nil)
      #expect(
        BrowserIssuer.endpoint(for: unknown + [rsa])
          == "https://dvv.fineid.fi/api/v1/cas/1111/certificate")
      #expect(
        BrowserIssuer.endpoint(for: [elliptic])
          == "https://dvv.fineid.fi/api/v1/cas/1112/certificate")
    }
  }
#endif
