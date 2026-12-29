// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// Accesses card-cached issuing CA certificates for leaf certificates.
///
/// Looks up intermediate or root CA certificates from `ChainMaterialCache`
/// as chain-building material only; never as trust anchors.
public enum IssuerCertificate {
  /// A browser may need the immediate issuer to match a TLS certificate
  /// request.
  ///
  /// Only the exact, current, signature-linked intermediate is
  /// presentation material. This grants no system or document trust.
  public static func presents(_ issuer: Data, for leaf: Data, at date: Date) -> Bool {
    guard
      let subject = CertificateIssuer.parsed(leaf),
      let authority = CertificateIssuer.parsed(issuer),
      CertificateFacts(der: leaf)?.isAuthenticationLeaf == true,
      CertificateFacts(der: issuer)?.isSelfIssued == false,
      CertificateIssuer.canIssueCertificates(authority),
      CertificateIssuer.namesMatch(subject: subject, issuer: authority),
      CertificateIssuer.isValid(subject, at: date),
      CertificateIssuer.isValid(authority, at: date)
    else { return false }
    return CertificateIssuer.platformVerdict(subject: subject, issuer: authority, at: date)
      == .accepted
  }

  /// Returns the matching intermediate in DER form from the chain material cache.
  public static func der(matching leafDER: Data) -> Data? {
    ChainMaterialCache.shared.der(matching: leafDER)
  }
}
