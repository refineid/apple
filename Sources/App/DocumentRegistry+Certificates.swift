// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

#if os(iOS) && REFINEID_LOCAL_CARD
  import UIKit
#endif

extension DocumentRegistry {
  /// One source's immutable public leaves and the last signing observation.
  ///
  /// The inventory has no credential, retry count or authority to use a key.
  /// A signing restriction must leave the authentication leaf available.
  internal struct ServedDocument: Sendable {
    internal let certificates: DocumentCertificates
    internal let signingCheck: PrimedIdentity.SigningCheck?

    internal init?(
      authentication: Data, signing: Data?, check: PrimedIdentity.SigningCheck?
    ) {
      guard let auth = CertBundle(leafDER: authentication, issuerDER: nil, role: .authentication)
      else { return nil }
      let qualified = signing.flatMap { der in
        CertBundle(leafDER: der, issuerDER: nil, role: .qualifiedSignature)
      }
      let offered = check == .eligible && signing != authentication ? qualified : nil
      guard let inventory = DocumentCertificates(auth: auth, signing: offered.map { [$0] } ?? [])
      else { return nil }
      certificates = inventory
      signingCheck = check
    }
  }

  /// Refuse a late read, even after an identical retap in the same slot.
  internal func remember(_ document: ServedDocument, for choice: SoleReader) {
    guard accepts(choice) else { return }
    servedReader = (choice, document)
  }

  /// A reader miss never falls back to the phone's stored document.
  internal func servedDocument(
    on route: CardSessionRoute, antenna: () -> ServedDocument?
  ) -> ServedDocument? {
    guard route.isCurrent(in: self) else { return nil }
    switch route {
    case .antenna:
      let document = antenna()
      return route.isCurrent(in: self) ? document : nil
    case .reader(let choice):
      guard servedReader?.owner == choice else { return nil }
      return servedReader?.document
    case .unavailable:
      return nil
    }
  }

  #if os(iOS) && REFINEID_LOCAL_CARD
    /// Read through the selected Keychain generation.
    ///
    /// Never retain a phone identity after locking, forgetting or switching cards.
    internal func servedDocument(on route: CardSessionRoute) -> ServedDocument? {
      servedDocument(on: route) {
        guard UIApplication.shared.isProtectedDataAvailable, let prime = PhoneCardPrime.current
        else { return nil }
        let check: PrimedIdentity.SigningCheck?
        switch prime {
        case .personal(let identity):
          check = identity.signingCheck
        case .organization:
          check = .eligible
        }
        return ServedDocument(
          authentication: prime.authenticationCertificate,
          signing: prime.signatureCertificate, check: check)
      }
    }
  #endif
}
