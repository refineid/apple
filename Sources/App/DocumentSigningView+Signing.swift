// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if os(iOS)

  import Foundation

  extension DocumentSigningView {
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
      let product = try await AsicSigner.sign(
        objects,
        pin2: access.pin2,
        transport: access.transport,
        cardAccessNumber: access.cardAccessNumber)
      return SignedDocument(product)
    }
  }

#endif
