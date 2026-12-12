// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import CardCore
import Foundation

/// Live signer-anchor discovery backed strictly by verified EU Trusted List
/// certificate-issuing services (`TrustedListStore`).
///
/// Card-read issuers (`EF.4336`, `ChainMaterialCache`) are chain-building
/// candidates only and never qualify as trust anchors.
extension ValidationMaterialCollector {
  #if DEBUG
    /// Explicit signer trust-anchor resolver injected for tests.
    @TaskLocal internal static var signerAnchorResolver: (@Sendable (Date) async -> Set<Data>)?
  #endif

  /// Collects complete evidence using the live signing environment.
  ///
  /// Anchors the document signer strictly on verified EU Trusted List
  /// qualified certificate-issuing services (`TrustedListStore`), so every
  /// supported card (including Finnish and Estonian eID) is anchored by the
  /// EU trust model rather than card-read CA files.
  internal static func collect(
    signerCertificate: Data,
    timestampTokens: [TimestampTokenVerifier.VerifiedToken]
  ) async throws -> PdfValidationStore.Material {
    let now = Date()
    let trustedAnchors: Set<Data>
    #if DEBUG
      if let resolver = Self.signerAnchorResolver {
        trustedAnchors = await resolver(now)
      } else {
        let trustedLists = try? await TrustedListStore.shared.signingAnchors().get()
        trustedAnchors = Set(
          trustedLists?.certificates(for: .certificateIssuing, at: now) ?? []
        )
      }
    #else
      let trustedLists = try? await TrustedListStore.shared.signingAnchors().get()
      trustedAnchors = Set(
        trustedLists?.certificates(for: .certificateIssuing, at: now) ?? []
      )
    #endif
    let anchors = Self.signerAnchors(
      for: signerCertificate,
      trustedAnchors: trustedAnchors,
      at: now
    )
    return try await Self.collect(
      signerCertificate: signerCertificate,
      timestampTokens: timestampTokens,
      dependencies: .live,
      signerTrustCertificates: anchors,
      signerCandidates: Array(anchors)
    )
  }

  /// Resolves signer anchors strictly from `trustedAnchors` that directly
  /// issued `signerCertificate` at `instant`.
  internal static func signerAnchors(
    for signerCertificate: Data,
    trustedAnchors: Set<Data>,
    at instant: Date
  ) -> Set<Data> {
    var anchors: Set<Data> = []
    for candidate in trustedAnchors
    where CertificateIssuer.isDirectlyIssued(signerCertificate, by: candidate, at: instant) {
      anchors.insert(candidate)
    }
    return anchors
  }

  /// Resolves signer anchors strictly from EU Trusted List
  /// `.certificateIssuing` certificates valid at `instant`.
  internal static func signerAnchors(
    for signerCertificate: Data,
    trustedListAnchors: TrustAnchors?,
    at instant: Date
  ) -> Set<Data> {
    let listed = Set(
      trustedListAnchors?.certificates(for: .certificateIssuing, at: instant) ?? []
    )
    return Self.signerAnchors(
      for: signerCertificate,
      trustedAnchors: listed,
      at: instant
    )
  }
}
