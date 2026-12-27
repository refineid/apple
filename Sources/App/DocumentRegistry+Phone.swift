// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  extension DocumentRegistry {
    /// An empty list of usable handles can still conceal a busy reader.
    internal var allowsPhone: Bool { readerPriority == .clear && insertions.isEmpty }

    /// Catalog membership alone never authorizes an operation.
    internal var remoteSelection: RemoteDocumentReader.Selection? {
      remoteSelection(for: .readAuthenticationCertificate)
    }

    internal func remoteSelection(
      for operation: RappRequesterOperation
    ) -> RemoteDocumentReader.Selection? {
      let registry = PersistentTokenRegistry.shared
      let signing = operation.requiresSigningAvailability
      guard PersistentTokenRegistry.followsPhone, allowsPhone,
        CardPresence.shared.hasCompletedInitialScan,
        !CardPresence.shared.blocksPhone, let phone,
        let session = registry.holderSession,
        !signing || registry.holderCardStatus?.signing.acceptsDocument == true,
        let binding = signing ? session.signingBinding : session.cardBinding,
        phone.pairing.pairID == session.pairID,
        PersistentTokenRegistry.pairedPhoneID(in: RappDeviceVault()) == session.pairID,
        registry.certificatePairID == session.pairID,
        registry.identityOffer.standing == .confirmed
      else { return nil }
      return RemoteDocumentReader.Selection(reader: phone, binding: binding)
    }

    /// Only the pairing named in the published token can confirm that identity.
    internal func confirmPhone(
      published: PersistentTokenPairing,
      authentication: CertBundle,
      session: PersistentTokenPairing,
      fingerprint: RappCertificateFingerprint
    ) {
      guard allowsPhone else { return }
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
      guard allowsPhone else {
        phone = nil
        return
      }
      if let identity = phone?.identity(at: Date()) {
        catalog[identity.documentID] = identity
      }
    }
  }
#endif
