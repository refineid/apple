// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import Foundation

  /// The visible stamp built from the identity the card supplied.
  extension SignDocumentModel {
    /// The placed mark advising verification of the electronic signature.
    internal func visibleStamp(on document: Data) -> DocumentSigner.VisibleStamp? {
      #if FEATURE_PDF_STAMP
        guard let state = stampState else { return nil }
        let rendered = PdfStampRenderer.stampMark()
        guard let placed = StampPlacement.placed(rendered, on: document) else {
          return nil
        }
        return DocumentSigner.VisibleStamp(
          mark: placed,
          signerCertificate: state.signerCertificate
        )
      #else
        return nil
      #endif
    }

    /// One PAdES signature, with the optional visible stamp.
    internal func signPdf(
      _ source: URL,
      access: DocumentSigner.SigningAccess,
      accessNumber: String
    ) async throws -> SignedDocument {
      // The card is read for the mark here, where the holder has
      // asked for a signature - not while they were still typing the
      // number that unlocks it.
      #if FEATURE_PDF_STAMP
        let visibleStamp: DocumentSigner.VisibleStamp?
        // The phone never reads a local stamp. DocumentSigner.resolveStampMark
        // places the standard verification mark when no local identity is supplied.
        if access.pin2 != nil, StampStore.isEnabled() {
          await readStamp(accessNumber: accessNumber)
          let document = try Data(contentsOf: source)
          visibleStamp = self.visibleStamp(on: document)
        } else {
          visibleStamp = nil
        }
      #else
        let visibleStamp: DocumentSigner.VisibleStamp? = nil
      #endif
      let document = try Data(contentsOf: source)
      let signedAt = Date()
      let pdfClaim = PdfIncrementalSigner.SignatureClaim(
        signedAt: signedAt,
        reason: nil,
        location: nil
      )
      let result = try await reportingPhases {
        try await DocumentSigner.sign(
          document,
          named: source.lastPathComponent,
          claim: pdfClaim,
          stamp: visibleStamp,
          access: access
        )
      }
      let signed = SignedDocument(result)
      #if DEBUG
        setNotice(signed.belowLongTerm?.notice)
      #endif
      return signed
    }
  }

#endif
