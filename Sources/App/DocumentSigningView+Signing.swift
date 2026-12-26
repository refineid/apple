// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import Foundation

  extension DocumentSigningView {
    internal static func shouldMarkLocalInitialPin2(
      usesRappSigning: Bool,
      error: Error
    ) -> Bool {
      guard !usesRappSigning,
        case DocumentSigner.Failure.card(.pin2ChangeRequired) = error
      else {
        return false
      }
      return true
    }

    internal static func makeSignedDocument(
      inputs: [Input],
      format: SignatureFormat,
      access: DocumentSigner.SigningAccess
    ) async throws -> SignedDocument {
      if format == .pades, let input = inputs.first {
        let product = try await DocumentSigner.sign(
          input.data,
          named: input.name,
          reason: nil,
          location: nil,
          access: access
        )
        return SignedDocument(product)
      }
      let objects = inputs.map { input in
        AsicSigner.dataObject(input.data, named: input.name)
      }
      let product = try await AsicSigner.sign(objects, access: access)
      return SignedDocument(product)
    }
  }

#endif
