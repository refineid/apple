// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(macOS)

  import Foundation
  import Testing

  @testable import CardCore

  /// CMS SignedData verification: detached `.p7s` asks for its content,
  /// attached `.p7m` and detached-with-content verify, and certs-only `.p7c`
  /// reports no signatures.
  @Suite
  internal struct CmsSignedDataFileTests {
    /// Text that is no DER at all.
    private static let notDer = Data("not a signature".utf8)

    @Test
    internal func detachedSignedDataRequiresContentAndVerifiesWithIt() throws {
      let fixture = try DocumentTrustFixture()
      let placeholder = try QualifiedDocumentCmsTests.placeholder()
      let cms = try fixture.cms(over: placeholder, .init(cmsCertificates: [fixture.issuing]))

      #expect(CmsSignedDataFile.isSignedData(cms))
      #expect(throws: DocumentVerification.Failure.detachedContentRequired) {
        try DocumentVerification.verify(document: cms, anchors: .empty)
      }

      let report = try DocumentVerification.verify(
        detachedSignature: cms,
        content: placeholder.signedOctets,
        anchors: fixture.anchors(anchorsAuthority: true),
        now: try #require(ISO8601DateFormatter().date(from: "2026-05-15T00:00:00Z"))
      )
      guard case .judged(let signature) = report.signatures.first else {
        Issue.record("Detached CAdES signature was not judged")
        return
      }
      #expect(signature.documentIntact)
      #expect(signature.signatureValid)
      #expect(signature.chainVerified)

      let tampered = try DocumentVerification.verify(
        detachedSignature: cms,
        content: Data("tampered content".utf8),
        anchors: fixture.anchors(anchorsAuthority: true),
        now: try #require(ISO8601DateFormatter().date(from: "2026-05-15T00:00:00Z"))
      )
      guard case .judged(let badSignature) = tampered.signatures.first else {
        Issue.record("Tampered CAdES signature was not judged")
        return
      }
      #expect(!badSignature.documentIntact)
      #expect(!badSignature.isValid)
    }

    @Test
    internal func certificatesOnlySignedDataReportsNoSignatures() {
      let signedData = DerEncoder.sequence([
        DerEncoder.integer(SignOids.cmsVersion),
        DerEncoder.setOf([]),
        DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.data)]),
        DerEncoder.setOf([]),
      ])
      let contentInfo = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.signedData),
        DerEncoder.tlv(DerValues.tagContext0Constructed, signedData),
      ])
      #expect(CmsSignedDataFile.isSignedData(contentInfo))
      #expect(throws: DocumentVerification.Failure.noSignatures) {
        try DocumentVerification.verify(document: contentInfo, anchors: .empty)
      }
    }

    @Test
    internal func otherContentIsNoSignedData() {
      let otherContentInfo = DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.data)])

      #expect(!CmsSignedDataFile.isSignedData(Self.notDer))
      #expect(!CmsSignedDataFile.isSignedData(otherContentInfo))
      #expect(!CmsSignedDataFile.isSignedData(PdfIncrementalSignerTests.minimalPdf))
    }
  }

#endif
