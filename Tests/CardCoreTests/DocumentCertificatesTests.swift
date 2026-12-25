// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@Suite
internal struct DocumentCertificatesTests {
  @Test
  internal func inventoryKeepsEachKeyProfileAndTheSigningOrder() throws {
    let auth = try DocumentFixture.leaf(.rsa3072, role: .authentication)
    let primary = try DocumentFixture.leaf(.rsa2048, role: .qualifiedSignature)
    let secondary = try DocumentFixture.leaf(.ecP256, role: .qualifiedSignature)
    let inventory = try #require(DocumentCertificates(auth: auth, signing: [primary, secondary]))
    #expect(inventory.auth?.keyProfile == .rsa3072)
    #expect(inventory.signing.map(\.keyProfile) == [.rsa2048, .ecdsaP256])
    #expect(primary.isCurrent(at: DocumentFixture.observation))
    #expect(!primary.isCurrent(at: .distantFuture))
  }

  @Test
  internal func rolesAndLeafIdentityAreCheckedBeforePublication() throws {
    let auth = try DocumentFixture.leaf(.ecP384, role: .authentication)
    let signing = try DocumentFixture.leaf(.ecP384, role: .qualifiedSignature)
    #expect(auth.keyProfile == .ecdsaP384)
    #expect(DocumentCertificates(auth: nil, signing: []) == nil)
    #expect(DocumentCertificates(auth: signing, signing: []) == nil)
    #expect(DocumentCertificates(auth: nil, signing: [auth]) == nil)
    #expect(DocumentCertificates(auth: auth, signing: [signing, signing]) == nil)
    #expect(CertBundle(leafDER: signing.leafDER, issuerDER: nil, role: .authentication) == nil)
  }

  @Test
  internal func malformedCertificateInputIsRejected() throws {
    let auth = try DocumentFixture.leaf(.ecP256, role: .authentication)
    #expect(CertBundle(leafDER: Data(), issuerDER: nil, role: .authentication) == nil)
    #expect(CertBundle(leafDER: auth.leafDER, issuerDER: Data(), role: .authentication) == nil)
    let trailing = auth.leafDER + auth.leafDER
    #expect(CertBundle(leafDER: trailing, issuerDER: nil, role: .authentication) == nil)
    let bundle = try #require(
      CertBundle(leafDER: auth.leafDER, issuerDER: auth.leafDER, role: .authentication))
    #expect(bundle.issuerDER == auth.leafDER)
  }
}
