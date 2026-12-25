// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The nonempty certificate inventory of one source, in reader order.
public struct DocumentCertificates: Equatable, Sendable {
  /// The selected client authentication leaf, if readable.
  public let auth: CertBundle?

  /// Distinct document signing leaves, each carrying its own key profile.
  public let signing: [CertBundle]

  /// Refuses empty inventories, duplicated leaves and swapped roles.
  public init?(auth: CertBundle?, signing: [CertBundle]) {
    guard auth != nil || !signing.isEmpty else { return nil }
    var seen = Set<Data>()
    if let auth {
      guard auth.role == .authentication else { return nil }
      seen.insert(auth.leafDER)
    }
    for certificate in signing {
      guard certificate.role == .qualifiedSignature,
        seen.insert(certificate.leafDER).inserted
      else { return nil }
    }
    self.auth = auth
    self.signing = signing
  }
}
