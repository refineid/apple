// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Testing

@Suite
internal struct IdentityDocumentTests {
  private static func entry(
    _ source: DocumentSource,
    others: [DocumentSource] = []
  ) -> IdentityDocument? {
    IdentityDocument(
      documentID: DocumentID(), source: source, otherSources: others,
      printedNumber: nil, holderLine: "Example")
  }

  @Test
  internal func knownKindsSeparateTravelFromPersonalUnsealing() {
    #expect(DocumentKind(model: .gemaltoMultiAppV42) == .finnishCitizenV31)
    #expect(DocumentKind(model: .thalesMultiAppV50) == .finnishCitizenV40)
    #expect(DocumentKind(model: .idemiaCosmoX) == .finnishOrganizationV50)
    #expect(DocumentKind(model: .finnishPassport) == .finnishPassport)
    #expect(DocumentKind(model: nil) == .unrecognized)
    for kind in DocumentKind.allCases {
      let profile = kind.capabilities
      let hasKeys =
        kind != .finnishPassport && kind != .unrecognized && kind != .remoteAuthentication
      #expect(profile.canAuthenticate == (hasKeys || kind == .remoteAuthentication))
      #expect(profile.canSignDocuments == hasKeys)
      #expect(profile.canManagePins == hasKeys)
      switch kind {
      case .finnishCitizenV31, .finnishCitizenV40, .finnishPassport:
        #expect(profile.supportsCanTravelDocument)
        #expect(profile.unsealCredential == .personalCan)

      case .estonianId2018, .estonianId2025:
        #expect(!profile.supportsCanTravelDocument)
        #expect(profile.unsealCredential == .personalCan)

      case .finnishOrganizationV50:
        #expect(!profile.supportsCanTravelDocument)
        #expect(profile.unsealCredential == .organizationCredential)

      case .unrecognized, .remoteAuthentication:
        #expect(!profile.supportsCanTravelDocument)
        #expect(profile.unsealCredential == nil)
      }
    }
  }

  @Test
  internal func passportCanAwaitAccessWithoutAcquiringAnIdentityKey() throws {
    let sealed = DocumentLifecycle.awaitingCan(refused: false)
    let passport = try #require(
      DocumentFixture(
        certificates: nil, status: nil, kind: .finnishPassport, lifecycle: sealed
      ).source)
    let entry = try #require(Self.entry(passport))
    #expect(entry.capabilities.supportsCanTravelDocument)
    #expect(entry.certificates == nil)
    #expect(!entry.readiness.canAuthenticate)
    #expect(!entry.readiness.canSign)
    #expect(!entry.readiness.canActivate)
    #expect(entry.localSources.count == 1)
    #expect(entry.remoteSources.isEmpty)
    let inventory = try DocumentFixture.certificates()
    #expect(
      DocumentFixture(certificates: inventory, status: nil, kind: .finnishPassport).source == nil)
    #expect(
      DocumentFixture(
        certificates: nil, status: nil, kind: .finnishOrganizationV50, lifecycle: sealed
      ).source == nil)
    #expect(
      DocumentFixture(
        certificates: nil, status: nil, kind: .finnishOrganizationV50,
        lifecycle: .awaitingCardSlot
      ).source != nil)
    #expect(
      DocumentFixture(
        certificates: nil, status: nil, kind: .estonianId2018,
        lifecycle: .awaitingActivation
      ).source == nil)
  }

  @Test
  internal func oneEffectiveReaderSuppliesAllOperationEvidence() throws {
    let inventory = try DocumentFixture.certificates()
    let authOnly = try #require(DocumentCertificates(auth: inventory.auth, signing: []))
    let first = try #require(
      DocumentFixture(
        certificates: authOnly, status: DocumentFixture.status(pin1: .locked, pin2: .verified)
      ).source)
    let second = try #require(
      DocumentFixture(
        certificates: inventory,
        status: DocumentFixture.status(pin1: .verified, pin2: .verified)
      ).source)
    let entry = try #require(Self.entry(first, others: [second]))
    #expect(entry.localSources.count == 2)
    #expect(entry.source.reader == first.reader)
    #expect(entry.certificates == authOnly)
    #expect(!entry.readiness.canAuthenticate)
    #expect(!entry.readiness.canSign)
    #expect(second.readiness.canAuthenticate)
    #expect(second.readiness.canSign)
    #expect(Self.entry(first, others: [first]) == nil)
  }

  @Test
  internal func matchingDisplayTextAndUnverifiedReportsNeverMerge() throws {
    let original = try DocumentFixture.certificates()
    let replacement = try DocumentFixture.certificates()
    let first = try #require(DocumentFixture(certificates: original, status: nil).source)
    let second = try #require(DocumentFixture(certificates: replacement, status: nil).source)
    let unknown = try #require(DocumentFixture(certificates: nil, status: nil).source)
    let another = try #require(DocumentFixture(certificates: nil, status: nil).source)
    let entry = try #require(Self.entry(first))
    let other = try #require(Self.entry(second))
    #expect(entry.displayTitle == other.displayTitle)
    #expect(entry.documentID != other.documentID)
    #expect(Self.entry(first, others: [second]) == nil)
    #expect(Self.entry(first, others: [unknown]) == nil)
    #expect(Self.entry(unknown, others: [another]) == nil)
  }

  @Test
  internal func retainedPhoneOfferKeepsIdentityWithoutOperationEligibility() throws {
    let inventory = try DocumentFixture.certificates()
    let reader = RemoteReaderID()
    #expect(
      DocumentFixture(certificates: nil, status: nil, kind: .remoteAuthentication).source == nil)
    #expect(
      DocumentSource(
        remote: reader, kind: .remoteAuthentication, certificates: inventory,
        availability: .retained, at: DocumentFixture.observation) == nil)
    let retained = try #require(
      DocumentSource(
        remote: reader, kind: .estonianId2025, certificates: inventory,
        availability: .retained, at: DocumentFixture.observation))
    let entry = try #require(Self.entry(retained))
    #expect(entry.localSources.isEmpty)
    #expect(entry.remoteSources == [reader])
    #expect(entry.certificates == inventory)
    #expect(entry.readiness.eligibleCertificates == nil)
    #expect(!entry.readiness.canAuthenticate)
    #expect(!entry.readiness.canSign)
    #expect(!entry.readiness.canActivate)
    let confirmed = try #require(
      DocumentSource(
        remote: reader, kind: .estonianId2025, certificates: inventory,
        availability: .confirmedAuthentication,
        at: DocumentFixture.observation))
    let eligible = try #require(confirmed.readiness.eligibleCertificates)
    #expect(eligible.auth == inventory.auth)
    #expect(eligible.signing.isEmpty)
    #expect(confirmed.readiness.canAuthenticate)
    #expect(!confirmed.readiness.canSign)
    let local = try #require(
      DocumentFixture(certificates: inventory, status: nil, kind: .estonianId2025).source)
    #expect(Self.entry(confirmed, others: [local]) == nil)
    #expect(Self.entry(local, others: [retained]) == nil)
    #expect(
      DocumentSource(
        remote: reader, kind: .finnishPassport, certificates: inventory,
        availability: .retained, at: DocumentFixture.observation) == nil)
  }
}
