// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Security

/// Select only a published RefineID identity, without inspecting subject names.
internal struct LoginIdentity: Sendable {
  internal let credential: URLCredential
  internal let validity: ClosedRange<Date>

  /// Filter eligibility before counting.
  ///
  /// An unidentified row or a published identity whose certificate cannot
  /// be read makes selection inconclusive.
  internal static func select<Row, Handle>(
    from rows: [Row],
    at date: Date,
    identifier: (Row) -> String?,
    certificate: (Row) -> (handle: Handle, der: Data)?
  ) -> (handle: Handle, profile: CertBundle)? {
    var result: (Handle, CertBundle)?
    for row in rows {
      guard let token = identifier(row), !token.isEmpty else { return nil }
      let local = CardTokenNamespace.isPublishedCardIdentity(tokenIdentifier: token)
      let remote = PersistentTokenIdentity.owns(tokenIdentifier: token)
      guard local || remote else { continue }
      guard let leaf = certificate(row) else { return nil }
      if local {
        guard let printed = TokenInstanceID.printedSerial(fromTokenIdentifier: token),
          PrintedSerial(printed: printed) != nil
        else { return nil }
      } else {
        let instance = PersistentTokenIdentity.instanceID(for: leaf.der)
        guard token == PersistentTokenIdentity.tokenPrefix + instance else { return nil }
      }
      guard let profile = CertBundle(leafDER: leaf.der, issuerDER: nil, role: .authentication),
        profile.isCurrent(at: date)
      else { continue }
      guard result == nil else { return nil }
      result = (leaf.handle, profile)
    }
    return result
  }

  private static func read(_ row: [CFString: Any]) -> (handle: SecIdentity, der: Data)? {
    guard let reference = row[kSecValueRef],
      CFGetTypeID(reference as CFTypeRef) == SecIdentityGetTypeID()
    else { return nil }
    let identity = unsafeDowncast(reference as AnyObject, to: SecIdentity.self)
    var certificate: SecCertificate?
    guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
      let certificate
    else { return nil }
    return (identity, SecCertificateCopyData(certificate) as Data)
  }

  internal static func current() -> Self? {
    let query: [CFString: Any] = [
      kSecClass: kSecClassIdentity,
      kSecAttrAccessGroup: kSecAttrAccessGroupToken,
      kSecReturnRef: true,
      kSecReturnAttributes: true,
      kSecMatchLimit: kSecMatchLimitAll,
    ]
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let matches = found as? [[CFString: Any]],
      let match = select(
        from: matches, at: Date(), identifier: { $0[kSecAttrTokenID] as? String }, certificate: read
      ),
      let certificate = SecCertificateCreateWithData(nil, match.profile.leafDER as CFData)
    else { return nil }
    let issuers = intermediates(for: certificate)
    let selected = URLCredential(
      identity: match.handle, certificates: issuers.isEmpty ? nil : issuers, persistence: .none)
    return Self(credential: selected, validity: match.profile.validity)
  }

  /// URLCredential takes intermediate certificates, with the leaf in the identity.
  private static func intermediates(for certificate: SecCertificate) -> [SecCertificate] {
    var result: SecTrust?
    guard
      SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &result)
        == errSecSuccess,
      let result, SecTrustSetNetworkFetchAllowed(result, false) == errSecSuccess,
      SecTrustEvaluateWithError(result, nil),
      let chain = SecTrustCopyCertificateChain(result) as? [SecCertificate]
    else { return [] }
    return Array(chain.dropFirst().dropLast())
  }
}
