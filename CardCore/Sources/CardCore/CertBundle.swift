// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One public leaf from a known key slot and its optional issuer.
///
/// The reader remains responsible for trust, revocation and key possession.
public struct CertBundle: Equatable, Sendable {
  /// Exact leaf bytes used to identify the certificate.
  public let leafDER: Data

  /// Optional issuer supplied by this source, without a trust decision.
  public let issuerDER: Data?

  /// The key role reported by the reader.
  public let role: CardSigningKey

  /// The algorithm family and size of this leaf's public key.
  public let keyProfile: CardKeyProfile

  /// Inclusive time window for scheduling a reader's next validity check.
  public let validity: ClosedRange<Date>

  /// Checks the certificate structure and role locally.
  ///
  /// Derives the profile from the leaf even when keys on the same document differ.
  public init?(leafDER: Data, issuerDER: Data?, role: CardSigningKey) {
    guard let leaf = CertificateIssuer.parsed(leafDER),
      let profile = CardKeyProfile.resolve(fromCertificate: leaf.certificate),
      let window = CertificateValidity.window(inDer: leafDER),
      window.notBefore <= window.notAfter
    else { return nil }
    if let issuerDER {
      guard let issuer = CertificateIssuer.parsed(issuerDER),
        CertificateIssuer.namesMatch(subject: leaf, issuer: issuer)
      else { return nil }
    }
    switch role {
    case .authentication:
      guard CertificateFacts(der: leafDER)?.isAuthenticationLeaf == true else { return nil }

    case .qualifiedSignature:
      guard CertificateIssuer.isPermittedDocumentSigner(leaf) else { return nil }
    }
    self.leafDER = leafDER
    self.issuerDER = issuerDER
    self.role = role
    keyProfile = profile
    validity = window.notBefore...window.notAfter
  }

  /// Whether this leaf covers the observation time.
  public func isCurrent(at date: Date) -> Bool { validity.contains(date) }
}
