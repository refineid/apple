// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(macOS)

  import Foundation
  import Testing

  @testable import CardCore

  /// ETSI TS 119 612 bounded LOTL pivot walking and offline cache re-verification.
  extension TrustedListTests {
    private static func signedLotl(
      sequenceNumber: UInt64,
      selfSigner: Data,
      nationalSigner: Data,
      pivotUris: [String],
      signingWith signer: TrustedListFixture.Operator
    ) throws -> Data {
      let uriEntries = pivotUris.map { uri in #"<URI xml:lang="en">\#(uri)</URI>"# }.joined()
      let schemeUris =
        uriEntries.isEmpty ? "" : "<SchemeInformationURI>\(uriEntries)</SchemeInformationURI>"
      let pointers = [
        TrustedListFixture.pointer(
          location: TrustedLists.listOfTheListsLocation,
          territory: TrustedListFixture.euTerritory,
          kind: TrustedListElement.euListOfTheListsType,
          mediaType: TrustedListElement.xmlMediaType,
          signer: selfSigner),
        TrustedListFixture.pointer(
          location: TrustedListFixture.nationalLocation,
          territory: TrustedListFixture.territory,
          kind: TrustedListElement.euGenericType,
          mediaType: TrustedListElement.xmlMediaType,
          signer: nationalSigner),
      ].joined()
      let xml = TrustedListFixture.document(
        """
        <SchemeInformation>
          <TSLVersionIdentifier>6</TSLVersionIdentifier>
          <TSLSequenceNumber>\(sequenceNumber)</TSLSequenceNumber>
          <TSLType>\(TrustedListElement.euListOfTheListsType)</TSLType>
          <SchemeOperatorName>
            <Name xml:lang="en">\(TrustedListFixture.listOfTheListsOperator)</Name>
          </SchemeOperatorName>
          <SchemeName><Name xml:lang="en">EU:Synthetic LOTL</Name></SchemeName>
          <SchemeTerritory>\(TrustedListFixture.euTerritory)</SchemeTerritory>
          \(schemeUris)
          <HistoricalInformationPeriod>65535</HistoricalInformationPeriod>
          <PointersToOtherTSL>\(pointers)</PointersToOtherTSL>
          <ListIssueDateTime>\(TrustedListFixture.issued)</ListIssueDateTime>
          <NextUpdate><dateTime>\(TrustedListFixture.nextUpdate)</dateTime></NextUpdate>
        </SchemeInformation>
        """
      )
      return try TrustedListFixture.signed(xml, by: signer)
    }

    @Test
    internal func candidatePivotLocationsAdmitsOnlySameOriginHttpsXml() {
      let xml = TrustedListFixture.document(
        """
        <SchemeInformation>
          <SchemeInformationURI>
            <URI xml:lang="en">https://ec.europa.eu/tools/lotl/pivots/pivot-101.xml</URI>
            <URI xml:lang="en">http://ec.europa.eu/tools/lotl/pivots/insecure.xml</URI>
            <URI xml:lang="en">https://evil.example/tools/lotl/pivots/cross-origin.xml</URI>
            <URI xml:lang="en">https://ec.europa.eu:8443/tools/lotl/pivots/other-port.xml</URI>
            <URI xml:lang="en">https://ec.europa.eu/tools/lotl/pivots/notice.pdf</URI>
            <URI xml:lang="en">https://ec.europa.eu/tools/lotl/eu-lotl.xml</URI>
            <URI xml:lang="en">https://ec.europa.eu/tools/lotl/pivots/pivot-101.xml</URI>
            <URI xml:lang="en">https://ec.europa.eu/tools/lotl/pivots/pivot-100.xml</URI>
          </SchemeInformationURI>
        </SchemeInformation>
        """
      )
      let candidates = TrustedLists.candidatePivotLocations(in: Data(xml.utf8))
      #expect(
        candidates == [
          "https://ec.europa.eu/tools/lotl/pivots/pivot-101.xml",
          "https://ec.europa.eu/tools/lotl/pivots/pivot-100.xml",
        ]
      )
    }

    @Test
    internal func lotlPivotWalkVerifiesSignerRotationAndReverifiesFromCache() throws {
      let fixture = try TrustedListFixture()
      let pivotSigner = try TrustedListFixture.makeOperator("Pivot Commission", kind: .rsaSha256)
      let rotated = try TrustedListFixture.makeOperator("Rotated Commission", kind: .rsaSha256)
      let pivot1 = "https://ec.europa.eu/tools/lotl/pivots/pivot-2.xml"
      let pivot2 = "https://ec.europa.eu/tools/lotl/pivots/pivot-3.xml"
      let served: [String: Data] = [
        pivot1: try Self.signedLotl(
          sequenceNumber: 2, selfSigner: pivotSigner.certificate,
          nationalSigner: fixture.national.certificate, pivotUris: [],
          signingWith: fixture.listOfTheLists),
        pivot2: try Self.signedLotl(
          sequenceNumber: 3, selfSigner: rotated.certificate,
          nationalSigner: fixture.national.certificate, pivotUris: [pivot1],
          signingWith: pivotSigner),
        TrustedListFixture.nationalLocation: try fixture.signedNationalList(
          services: fixture.services()),
      ]
      let currentLotlBytes = try Self.signedLotl(
        sequenceNumber: 4, selfSigner: rotated.certificate,
        nationalSigner: fixture.national.certificate, pivotUris: [pivot2, pivot1],
        signingWith: rotated)
      let reading = try TrustedLists.read(
        listOfTheLists: currentLotlBytes,
        signers: [fixture.listOfTheLists.certificate],
        national: { location in served[location] },
        fetchedAt: try TrustedListFixture.instant(TrustedListFixture.fetched)
      )
      #expect(reading.lists.listOfTheLists.sequenceNumber == 4)
      #expect(reading.lists.pivotLocations == [pivot1, pivot2])
      #expect(reading.cache.contains { record in record.location == pivot1 })
      #expect(reading.cache.contains { record in record.location == pivot2 })

      let offline = try TrustedLists.fromCache(
        reading.cache, signers: [fixture.listOfTheLists.certificate])
      #expect(offline.listOfTheLists.sequenceNumber == 4)
      #expect(offline.pivotLocations == [pivot1, pivot2])
      let anchors = TrustAnchors(
        trustedLists: offline,
        at: try TrustedListFixture.instant(TrustedListFixture.fetched))
      #expect(!anchors.anchors.isEmpty)
    }

    @Test
    internal func lotlPivotWalkRejectsSequenceRollback() throws {
      let fixture = try TrustedListFixture()
      let rotatedSigner = try TrustedListFixture.makeOperator(
        "Rotated Commission Signer", kind: .rsaSha256)
      let pivotLocation = "https://ec.europa.eu/tools/lotl/pivots/pivot-10.xml"

      let pivotBytes = try Self.signedLotl(
        sequenceNumber: 10,
        selfSigner: rotatedSigner.certificate,
        nationalSigner: fixture.national.certificate,
        pivotUris: [],
        signingWith: fixture.listOfTheLists
      )
      // Current LOTL has sequenceNumber == 10 (not strictly greater than pivot's 10).
      let rolledBackLotlBytes = try Self.signedLotl(
        sequenceNumber: 10,
        selfSigner: rotatedSigner.certificate,
        nationalSigner: fixture.national.certificate,
        pivotUris: [pivotLocation],
        signingWith: rotatedSigner
      )
      #expect(throws: TrustedListError.rollback) {
        _ = try TrustedLists.readListOfTheListsWithPivots(
          rolledBackLotlBytes,
          signers: [fixture.listOfTheLists.certificate],
          fetch: { location in location == pivotLocation ? pivotBytes : nil }
        )
      }
    }
  }

#endif
