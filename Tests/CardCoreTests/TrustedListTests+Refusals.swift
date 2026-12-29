// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import Foundation
  import Testing

  @testable import CardCore

  /// What the reader refuses: wrong signers, changed bytes, no
  /// signature, the wrong list type, and lists beyond a bound.
  extension TrustedListTests {
    /// The outcome of the served national list when `national` is
    /// handed out for its location.
    private static func outcome(
      _ fixture: TrustedListFixture,
      national: Data
    ) throws -> Result<TrustedList, TrustedLists.ListFailure> {
      let lists = try TrustedLists.read(
        listOfTheLists: try fixture.signedListOfTheLists(nextUpdate: TrustedListFixture.nextUpdate),
        signers: [fixture.listOfTheLists.certificate],
        national: { location in location == TrustedListFixture.nationalLocation ? national : nil },
        fetchedAt: try TrustedListFixture.instant(TrustedListFixture.fetched)
      ).lists
      return try #require(
        lists.national.first { list in list.territory == TrustedListFixture.territory }
      ).outcome
    }

    @Test("List dates and current and historical service dates require an explicit zone")
    internal func unzonedTimes() throws {
      let fixture = try TrustedListFixture()
      let xml = TrustedListFixture.nationalXml(services: fixture.services())
      let dates = [
        (TrustedListFixture.issued, "ListIssueDateTime", "ListIssueDateTime"),
        (TrustedListFixture.nextUpdate, "dateTime", "NextUpdate"),
        (TrustedListFixture.withdrawn, "StatusStartingTime", "StatusStartingTime"),
        (TrustedListFixture.supervised, "StatusStartingTime", "StatusStartingTime"),
      ]
      for (instant, tag, field) in dates {
        let target = "<\(tag)>\(instant)</\(tag)>"
        let occurrence = try #require(xml.range(of: target))
        try #require(!xml[occurrence.upperBound...].contains(target))
        var changed = xml
        changed.replaceSubrange(occurrence, with: "<\(tag)>\(instant.dropLast())</\(tag)>")
        let signed = try TrustedListFixture.signed(changed, by: fixture.national)
        let outcome = try Self.outcome(fixture, national: signed)
        #expect(outcome == .failure(.unreadable(.malformed("\(field) is not a dateTime"))))
      }
    }

    @Test
    internal func aListSignedByAnUnlistedKeyIsRefused() throws {
      let fixture = try TrustedListFixture()
      let unlisted = try TrustedListFixture.signed(
        TrustedListFixture.nationalXml(services: fixture.services()), by: fixture.listOfTheLists)
      #expect(
        try Self.outcome(fixture, national: unlisted) == .failure(.unreadable(.signerNotEntitled)))
      #expect(throws: TrustedListError.signerNotEntitled) {
        try TrustedList.read(
          try fixture.signedListOfTheLists(nextUpdate: nil),
          signers: [fixture.national.certificate])
      }
      #expect(throws: TrustedListError.signerNotEntitled) {
        try TrustedList.read(try fixture.signedListOfTheLists(nextUpdate: nil), signers: [])
      }
    }

    @Test
    internal func aChangedListFailsItsSignature() throws {
      let fixture = try TrustedListFixture()
      let signed = try #require(
        String(data: try fixture.signedNationalList(services: fixture.services()), encoding: .utf8))
      let changed = signed.replacingOccurrences(
        of: TrustedListFixture.nationalOperator, with: "Another Supervisory Body")
      #expect(changed != signed)
      #expect(
        try Self.outcome(fixture, national: Data(changed.utf8))
          == .failure(.unreadable(.signatureInvalid)))
    }

    @Test
    internal func anUnsignedListIsRefused() throws {
      let fixture = try TrustedListFixture()
      let unsigned = Data(TrustedListFixture.nationalXml(services: fixture.services()).utf8)
      #expect(try Self.outcome(fixture, national: unsigned) == .failure(.unreadable(.noSignature)))
    }

    @Test
    internal func aNationalListReadAsTheListOfTheListsIsRefused() throws {
      let fixture = try TrustedListFixture()
      #expect(throws: TrustedListError.notListOfTheLists) {
        try TrustedLists.read(
          listOfTheLists: try fixture.signedNationalList(services: fixture.services()),
          signers: [fixture.national.certificate],
          national: { _ in nil },
          fetchedAt: try TrustedListFixture.instant(TrustedListFixture.fetched))
      }
      let lotl = try fixture.signedListOfTheLists(nextUpdate: nil)
      #expect(
        try Self.outcome(fixture, national: lotl) == .failure(.unreadable(.signerNotEntitled)))
    }

    @Test
    internal func aServiceWithTooLongAHistoryIsRefused() throws {
      let fixture = try TrustedListFixture()
      let history = Array(
        repeating: (TrustService.Status.granted, TrustedListFixture.granted),
        count: TrustedList.maximumHistory + 1)
      let services = TrustedListFixture.service(
        type: TrustedListElement.qualifiedCertificatesType,
        name: TrustedListFixture.certificateService, certificate: fixture.hierarchy.issuing,
        current: (.granted, TrustedListFixture.granted), history: history)
      let long = try fixture.signedNationalList(services: services)
      #expect(try Self.outcome(fixture, national: long) == .failure(.unreadable(.bound(.history))))
    }

    @Test
    internal func aSignatureWithOtherThanTwoReferencesIsRefused() throws {
      let fixture = try TrustedListFixture()
      let signed = try #require(
        String(data: try fixture.signedNationalList(services: fixture.services()), encoding: .utf8))
      let marker = "</ds:SignedInfo>"
      let extra =
        "<ds:Reference URI=\"#ID0001\"><ds:DigestMethod Algorithm=\""
        + AsicVerification.XmlDigestMethod.sha256.uri + "\"/>"
        + "<ds:DigestValue>\(TrustedListFixture.digest(Data()))</ds:DigestValue></ds:Reference>"
      let three = signed.replacingOccurrences(of: marker, with: extra + marker)
      #expect(three != signed)
      guard
        case .failure(.unreadable(.malformed)) = try Self.outcome(
          fixture, national: Data(three.utf8))
      else {
        Issue.record("A signature with three references was not refused as malformed")
        return
      }
    }

    @Test
    internal func aSignerThisVerifierDoesNotKnowIsUnverifiable() throws {
      let fixture = try TrustedListFixture()
      let signed = try #require(
        String(data: try fixture.signedNationalList(services: fixture.services()), encoding: .utf8))
      let unknown = signed.replacingOccurrences(
        of: "xmldsig-more#ecdsa-sha256", with: "xmldsig-more#ecdsa-sha1")
      #expect(unknown != signed)
      guard
        case .failure(.unreadable(.unverifiable)) = try Self.outcome(
          fixture, national: Data(unknown.utf8))
      else {
        Issue.record("An unknown signature algorithm was not refused as unverifiable")
        return
      }
    }

    @Test
    internal func sequenceNumberZeroOrMissingIsRefusedAndRollbackComparesOrder() throws {
      let fixture = try TrustedListFixture()
      let validXml = TrustedListFixture.nationalXml(services: fixture.services())
      let zeroXml = validXml.replacingOccurrences(
        of: "<TSLSequenceNumber>1</TSLSequenceNumber>",
        with: "<TSLSequenceNumber>0</TSLSequenceNumber>")
      let missingXml = validXml.replacingOccurrences(
        of: "<TSLSequenceNumber>1</TSLSequenceNumber>",
        with: "")
      let zeroSigned = try TrustedListFixture.signed(zeroXml, by: fixture.national)
      let missingSigned = try TrustedListFixture.signed(missingXml, by: fixture.national)
      #expect(
        try Self.outcome(fixture, national: zeroSigned)
          == .failure(.unreadable(.malformed("TSLSequenceNumber is not a positive integer"))))
      #expect(
        try Self.outcome(fixture, national: missingSigned)
          == .failure(.unreadable(.malformed("TSLSequenceNumber"))))

      let earlier = try TrustedListFixture.instant("2026-06-01T00:00:00Z")
      let later = try TrustedListFixture.instant("2026-06-02T00:00:00Z")
      let base = TrustedList(
        kind: .euGeneric, sequenceNumber: 10, territory: "FI", operatorName: "Op",
        issuedAt: later, nextUpdate: nil, pointers: [], services: [], signer: Data())
      let lowerSeq = TrustedList(
        kind: .euGeneric, sequenceNumber: 9, territory: "FI", operatorName: "Op",
        issuedAt: later.addingTimeInterval(3_600), nextUpdate: nil, pointers: [], services: [],
        signer: Data())
      let sameSeqEarlier = TrustedList(
        kind: .euGeneric, sequenceNumber: 10, territory: "FI", operatorName: "Op",
        issuedAt: earlier, nextUpdate: nil, pointers: [], services: [], signer: Data())
      let sameSeqSameTime = TrustedList(
        kind: .euGeneric, sequenceNumber: 10, territory: "FI", operatorName: "Op",
        issuedAt: later, nextUpdate: nil, pointers: [], services: [], signer: Data())
      let higherSeq = TrustedList(
        kind: .euGeneric, sequenceNumber: 11, territory: "FI", operatorName: "Op",
        issuedAt: earlier, nextUpdate: nil, pointers: [], services: [], signer: Data())
      #expect(lowerSeq.isRollback(of: base))
      #expect(sameSeqEarlier.isRollback(of: base))
      #expect(!sameSeqSameTime.isRollback(of: base))
      #expect(!higherSeq.isRollback(of: base))
    }
  }

#endif
