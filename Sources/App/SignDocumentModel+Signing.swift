// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import Foundation

  /// Signing one document: in memory first, then to the place chosen.
  extension SignDocumentModel {
    /// Signs the pending document, then asks `choose` where it goes.
    ///
    /// The signature is finished in memory first, so the place it is
    /// offered under already carries its best signature time. A choice
    /// answered with nothing leaves nothing written.
    internal struct Pin2Input {
      internal let access: DocumentSigner.SigningAccess
      internal let demoDigits: String

      @MainActor
      internal init(entry: Pin2Entry?, demoDigits: String) {
        access = DocumentSigner.SigningAccess(
          pin2: entry, transport: .reader, cardAccessNumber: nil)
        self.demoDigits = demoDigits
      }
    }

    internal func sign(
      pin2: Pin2Input,
      format: SignatureFormat,
      destination choose: DestinationChoice
    ) async {
      guard let source = pending, !working else { return }
      let appearance = beginSigning()
      defer { endSigning() }
      guard
        let finished = await signature(
          of: source,
          pin2: pin2,
          format: format,
          appearance: appearance
        )
      else { return }
      show(nil)
      _ = await save(
        finished,
        originals: [source],
        refusal: String(localized: "The signed document cannot replace the original."),
        choose: choose
      )
    }

    internal func sign(
      pin2: String,
      format: SignatureFormat,
      destination choose: DestinationChoice
    ) async {
      await sign(
        pin2: Pin2Input(entry: Pin2Entry(digits: pin2), demoDigits: pin2),
        format: format,
        destination: choose
      )
    }

    /// One document signed in memory; nil leaves the cause in `failure`.
    ///
    /// Internal, not private: a pile signs each of its documents here.
    internal func signature(
      of source: URL,
      pin2: Pin2Input,
      format: SignatureFormat,
      appearance: Int
    ) async -> SignedDocument? {
      if DemoMode.shared.isActive {
        return await signWithVirtualCard(
          pin2: pin2.demoDigits, from: source, appearance: appearance
        )
      }
      do {
        switch format {
        case .asice:
          return try await signContainer([source], access: pin2.access)

        case .pades:
          return try await signPdf(source, access: pin2.access)
        }
      } catch {
        report(error, from: appearance)
        return nil
      }
    }

    /// One PAdES signature, stamped when the visible stamp preference is enabled.
    internal func signPdf(
      _ source: URL,
      access: DocumentSigner.SigningAccess
    ) async throws -> SignedDocument {
      let document = try Data(contentsOf: source)
      let result = try await reportingPhases {
        try await DocumentSigner.sign(
          document,
          named: source.lastPathComponent,
          reason: nil,
          location: nil,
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
