// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  extension DocumentRegistry {
    /// Only the pairing named in the published token can confirm that identity.
    internal func confirmPhone(
      published: PersistentTokenPairing,
      authentication: CertBundle,
      session: PersistentTokenPairing,
      fingerprint: RappCertificateFingerprint
    ) {
      guard insertions.isEmpty else { return }
      if phone?.matches(pairing: published, authentication: authentication) != true {
        phone = RemoteDocumentReader(pairing: published, authentication: authentication)
      }
      if phone?.confirm(session: session, fingerprint: fingerprint, at: Date()) != true {
        phone = nil
      }
      rebuild()
    }

    internal func retainPhone() {
      guard phone != nil else { return }
      phone?.retain()
      rebuild()
    }

    internal func withdrawPhone() {
      guard phone != nil else { return }
      phone = nil
      rebuild()
    }

    /// Losing local priority never restores an old offer without confirmation.
    internal func includePhone(in catalog: inout [DocumentID: IdentityDocument]) {
      guard insertions.isEmpty else {
        phone = nil
        return
      }
      if let identity = phone?.identity(at: Date()) {
        catalog[identity.documentID] = identity
      }
    }
  }
#endif
