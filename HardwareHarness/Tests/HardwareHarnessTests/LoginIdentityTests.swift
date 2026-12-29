// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import HardwareHarnessLib

@Suite("Offline probe identity selection")
internal struct LoginIdentityTests {
  internal struct Row {
    internal let token: String?
    internal let der: Data?
  }

  private static func binding(_ rows: [Row], at date: Date) -> LoginIdentity.Binding? {
    LoginIdentity.select(
      from: rows, at: date, identifier: \.token,
      certificate: { row -> (handle: String, der: Data)? in
        guard let der = row.der, let token = row.token else { return nil }
        return (token, der)
      })?.binding
  }

  private static func selected(_ rows: [Row], at date: Date) -> String? {
    binding(rows, at: date)?.token
  }

  @Test
  internal func onlyOnePublishedProviderIdentityIsEligible() throws {
    let instance = try #require(
      TokenInstanceID(chipSerial: MockCardCertificate.syntheticChipSerial))
    let card = CardTokenNamespace.tokenIdentifier(for: instance)
    let leaf = try MockCardCertificate.makeCertificate(commonName: "Synthetic Developer")
    let profile = try #require(CertBundle(leafDER: leaf, issuerDER: nil, role: .authentication))
    let now = profile.validity.lowerBound
    let phone = PersistentTokenIdentity.tokenPrefix + PersistentTokenIdentity.instanceID(for: leaf)
    let remote = Row(token: phone, der: leaf)
    let local = Row(token: card, der: leaf)
    let other = Row(token: "unrelated.provider:synthetic", der: nil)
    #expect(Self.selected([other, local], at: now) == card)
    #expect(Self.selected([remote], at: now) == phone)
    #expect(Self.selected([other], at: now) == nil)
    #expect(Self.selected([], at: now) == nil)
    #expect(Self.selected([local, remote], at: now) == nil)
    #expect(Self.selected([local, local], at: now) == nil)
    #expect(Self.selected([Row(token: nil, der: nil), local], at: now) == nil)
    #expect(Self.selected([Row(token: card, der: nil), remote], at: now) == nil)
    #expect(Self.selected([Row(token: card, der: Data())], at: now) == nil)
    #expect(Self.selected([Row(token: phone + "x", der: leaf)], at: now) == nil)
    let displaced = CardTokenNamespace.tokenPrefix + PersistentTokenIdentity.instanceID(for: leaf)
    #expect(Self.selected([Row(token: displaced, der: leaf)], at: now) == nil)
    #expect(Self.selected([local], at: .distantFuture) == nil)
    #expect(Self.selected([local], at: .distantPast) == nil)
  }

  @Test
  internal func recheckRejectsRemovedReplacedOrAmbiguousIdentities() throws {
    let instance = try #require(
      TokenInstanceID(chipSerial: MockCardCertificate.syntheticChipSerial))
    let token = CardTokenNamespace.tokenIdentifier(for: instance)
    let leaf = try MockCardCertificate.makeCertificate(commonName: "Synthetic Developer")
    let replacement = try MockCardCertificate.makeCertificate(commonName: "Synthetic Developer")
    let profile = try #require(CertBundle(leafDER: leaf, issuerDER: nil, role: .authentication))
    let now = profile.validity.lowerBound
    let phone = PersistentTokenIdentity.tokenPrefix + PersistentTokenIdentity.instanceID(for: leaf)
    let remote = Row(token: phone, der: leaf)
    let local = Row(token: token, der: leaf)
    let original = try #require(Self.binding([local], at: now))
    let target = try HarnessLogin.Target(label: "Synthetic", address: "https://probe.invalid")
    let httpsPort = 443  // RFC 9110 section 4.2.2.
    let origin = URLProtectionSpace(
      host: "probe.invalid", port: httpsPort, protocol: "https", realm: nil,
      authenticationMethod: NSURLAuthenticationMethodClientCertificate)
    for rows in [[], [remote], [local, remote], [Row(token: token, der: replacement)], [local]] {
      var result = LoginSession.Result(target: target, validity: profile.validity)
      let granted = result.allow(
        space: origin, previousFailures: 0, failure: nil,
        stillSelected: original == Self.binding(rows, at: now), at: now)
      let unchanged = rows.count == 1 && rows.first?.token == token && rows.first?.der == leaf
      #expect(granted == unchanged)
      #expect(result.offered == unchanged)
    }
  }

  @Test
  internal func ignoresSigningOnlyAndExpiredLeavesBeforeCheckingUniqueness() throws {
    let instance = try #require(
      TokenInstanceID(chipSerial: MockCardCertificate.syntheticChipSerial))
    let card = CardTokenNamespace.tokenIdentifier(for: instance)
    let leaf = try MockCardCertificate.makeCertificate(commonName: "Synthetic Developer")
    let profile = try #require(CertBundle(leafDER: leaf, issuerDER: nil, role: .authentication))
    let now = profile.validity.upperBound
    let current = Row(token: card, der: leaf)
    let signing = try MockCardCertificate.makeCertificate(
      commonName: "Synthetic Signer", role: .qualifiedSignature)
    let qualified = try #require(
      CertBundle(leafDER: signing, issuerDER: nil, role: .qualifiedSignature))
    #expect(qualified.isCurrent(at: now))
    let wrong = Row(token: card, der: signing)
    #expect(Self.selected([wrong], at: now) == nil)
    #expect(Self.selected([wrong, current], at: now) == card)

    // Change only the mock's notAfter for a structural test. No trust
    // decision or signature verification is performed by identity selection.
    var expired = leaf
    let end = try #require(expired.range(of: Data("20350101000000Z".utf8)))
    expired.replaceSubrange(end, with: "20340101000000Z".utf8)
    let old = try #require(CertBundle(leafDER: expired, issuerDER: nil, role: .authentication))
    #expect(!old.isCurrent(at: now))
    let stale = Row(token: card, der: expired)
    #expect(Self.selected([stale, current], at: now) == card)
    #expect(Self.selected([current, stale], at: now) == card)
  }
}
