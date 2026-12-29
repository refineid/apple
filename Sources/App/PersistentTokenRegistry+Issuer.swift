// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import CryptoTokenKit
  import Foundation
  import Security

  /// Untrusted certificate fields may select a known public directory
  /// entry.
  ///
  /// They cannot choose an arbitrary host, path or query.
  internal enum BrowserIssuer {
    private static let directory = [
      "http://proxy.fineid.fi/ca/dvvtp5rc.crt": "https://dvv.fineid.fi/api/v1/cas/1111/certificate",
      "http://proxy.fineid.fi/ca/dvvtp5ec.crt": "https://dvv.fineid.fi/api/v1/cas/1112/certificate",
    ]

    internal static func endpoint(for addresses: [String]) -> String? {
      addresses.lazy.compactMap { Self.directory[$0] }.first
    }

    internal static func resolve(_ leaf: Data) async -> Data? {
      if let cached = IssuerCertificate.der(matching: leaf),
        IssuerCertificate.presents(cached, for: leaf, at: Date())
      {
        return cached
      }
      guard let facts = CertificateFacts(der: leaf), facts.isAuthenticationLeaf,
        let address = Self.endpoint(for: facts.issuerCertificateUrls), !Task.isCancelled
      else { return nil }
      return try? await SigningNetwork.get(address, allowingListSize: false)
    }

    internal static func item(
      _ issuer: Data, for leaf: Data, at date: Date
    ) -> TKTokenKeychainCertificate? {
      guard IssuerCertificate.presents(issuer, for: leaf, at: date),
        let certificate = SecCertificateCreateWithData(nil, issuer as CFData)
      else { return nil }
      return TKTokenKeychainCertificate(
        certificate: certificate, objectID: CardTokenNamespace.issuerCertificateObjectID)
    }
  }

  extension PersistentTokenRegistry {
    /// A phone supplies its authentication leaf.
    ///
    /// Safari filters identities by issuer before asking the token to sign.
    /// Publish the leaf immediately and supplement the same configuration
    /// if its issuer is available.
    internal func supplyIssuer(for auth: CertBundle, pairing: PersistentTokenPairing) {
      issuerLookup?.cancel()
      issuerLookup = Task {
        let leaf = auth.leafDER
        guard let issuer = await BrowserIssuer.resolve(leaf), !Task.isCancelled,
          Self.followsPhone, !CardPresence.shared.blocksPhone,
          certificateDER == leaf, certificatePairID == pairing.pairID,
          let configuration = Self.driverConfiguration?.tokenConfigurations[
            PersistentTokenIdentity.instanceID(for: leaf)],
          configuration.configurationData == pairing.configurationData,
          Self.publishedCertificateDER() == leaf,
          let item = BrowserIssuer.item(issuer, for: leaf, at: Date())
        else { return }
        configuration.keychainItems.append(item)
      }
    }
  }
#endif
