// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import CryptoTokenKit
  import Foundation
  import RappEngine
  import Security

  extension PersistentTokenRegistry {
    /// What became of one attempt to offer a borrowed identity.
    internal enum PublishOutcome: Equatable {
      /// The driver holds the certificate; Safari can be offered it.
      case published

      /// A card in a reader outranks the phone; nothing was offered.
      case readerHasPriority

      /// Remote use is off; nothing was offered.
      case remoteUseOff

      /// Asking again for the same leaf cannot make it eligible.
      case invalidCertificate(window: ClosedRange<Date>?)

      /// The chosen pairing cannot support this publication.
      case notPublished
      /// CryptoTokenKit could not register the selected identity.
      case driverUnavailable
    }

    /// The certificate this driver is currently offering, if any.
    internal static func publishedCertificateDER() -> Data? {
      guard let driver = driverConfiguration else { return nil }
      for configuration in driver.tokenConfigurations.values {
        guard
          let item = try? configuration.certificate(
            for: PersistentTokenIdentity.certificateObjectID
          )
        else {
          continue
        }
        return item.data
      }
      return nil
    }

    internal static func makeKeychainItems(
      for certificate: SecCertificate,
      profile: CardKeyProfile
    ) -> (TKTokenKeychainCertificate, TKTokenKeychainKey)? {
      guard
        let certificateItem = TKTokenKeychainCertificate(
          certificate: certificate,
          objectID: PersistentTokenIdentity.certificateObjectID
        ),
        let keyItem = TKTokenKeychainKey(
          certificate: certificate,
          objectID: PersistentTokenIdentity.keyObjectID
        )
      else {
        return nil
      }
      certificateItem.label = authenticationLabel
      keyItem.label = authenticationLabel
      keyItem.keyType = profile.keyType
      keyItem.keySizeInBits = profile.keySizeInBits
      keyItem.canSign = true
      keyItem.canDecrypt = false
      keyItem.canPerformKeyExchange = false
      keyItem.isSuitableForLogin = true
      return (certificateItem, keyItem)
    }

    /// The pairing the published identity was offered for, as the token
    /// configuration the extension reads names it.
    internal static func publishedPairID() -> Data? {
      guard let driver = driverConfiguration else { return nil }
      for configuration in driver.tokenConfigurations.values {
        guard
          let pairing = PersistentTokenPairing(
            configurationData: configuration.configurationData)
        else { continue }
        return pairing.pairID
      }
      return nil
    }

    /// The paired phone's pairing, which an identity published now is
    /// offered for.
    ///
    /// The token configuration names it by its identifier; its keys stay
    /// in `vault`.
    internal static func publishedPairing(in vault: RappDeviceVault) -> PersistentTokenPairing? {
      pairedPhoneID(in: vault).flatMap(PersistentTokenPairing.init(pairID:))
    }

    /// Offers `certificateDER` as the borrowed identity and answers what
    /// became of it.
    ///
    /// The holder line and certificate are set only once the token
    /// configuration exists, so the window never names a person Safari
    /// cannot be offered.
    @discardableResult
    internal static func publish(_ certificateDER: Data) -> PublishOutcome {
      guard Self.dialsPhones else { return .notPublished }
      guard !CardPresence.shared.blocksPhone else { return .readerHasPriority }
      guard remoteUseOn else { return .remoteUseOff }
      guard let pairing = shared.offerPairing(for: certificateDER) else { return .notPublished }
      return publish(certificateDER, for: pairing)
    }

    private static func publish(
      _ certificateDER: Data, for pairing: PersistentTokenPairing
    ) -> PublishOutcome {
      guard
        let auth = CertBundle(leafDER: certificateDER, issuerDER: nil, role: .authentication)
      else { return .invalidCertificate(window: nil) }
      guard auth.isCurrent(at: Date()) else {
        return .invalidCertificate(window: auth.validity)
      }
      guard
        let certificate = SecCertificateCreateWithData(nil, certificateDER as CFData),
        let (certificateItem, keyItem) = makeKeychainItems(
          for: certificate, profile: auth.keyProfile)
      else { return .invalidCertificate(window: nil) }

      guard let driver = driverConfiguration else { return .driverUnavailable }
      let instanceID = PersistentTokenIdentity.instanceID(for: certificateDER)
      #if targetEnvironment(simulator)
        let issuer = BrowserIssuer.provisioned(for: certificateDER)
        let current = try? driver.tokenConfigurations[instanceID]?.certificate(
          for: CardTokenNamespace.issuerCertificateObjectID)
        let issuerChanged = current?.data != issuer?.data
      #else
        let issuerChanged = false
      #endif
      if driver.tokenConfigurations.count != 1 || issuerChanged
        || driver.tokenConfigurations[instanceID]?.configurationData != pairing.configurationData
        || publishedCertificateDER() != certificateDER
      {
        for existingID in driver.tokenConfigurations.keys {
          driver.removeTokenConfiguration(for: existingID)
        }
        let configuration = driver.addTokenConfiguration(for: instanceID)
        configuration.configurationData = pairing.configurationData
        let items: [TKTokenKeychainItem] = [certificateItem, keyItem]
        #if targetEnvironment(simulator)
          configuration.keychainItems = items + (issuer.map { [$0] } ?? [])
        #else
          configuration.keychainItems = items
        #endif
      }
      guard publishedCertificateDER() == certificateDER, publishedPairID() == pairing.pairID else {
        withdrawPublishedIdentity()
        return .driverUnavailable
      }
      return shared.recordPublication(auth, pairing: pairing)
    }

    private func recordPublication(
      _ auth: CertBundle, pairing: PersistentTokenPairing
    ) -> PublishOutcome {
      certificateDER = auth.leafDER
      certificatePairID = pairing.pairID
      holderLine = DistinguishedName.holderLine(fromCertificate: auth.leafDER)
      confirmDocument(auth, pairing: pairing)
      identityOffer.rejectedLeaf = nil
      watchValidity(auth.validity)
      guard certificateDER == auth.leafDER else {
        return .invalidCertificate(window: auth.validity)
      }
      #if os(macOS)
        LoginIdentityModel.shared.refresh()
      #endif
      return .published
    }

    /// A held session can belong to a different phone than the default pairing.
    private func offerPairing(for certificate: Data) -> PersistentTokenPairing? {
      let vault = RappDeviceVault()
      guard let session = holderSession else { return Self.publishedPairing(in: vault) }
      guard case .present(let fingerprint)? = holderCardStatus?.card,
        RappCertificateFingerprint(certificate: certificate) == fingerprint,
        (try? vault.activePairIDs().contains(session.pairID)) == true
      else { return nil }
      return PersistentTokenPairing(pairID: session.pairID)
    }

    /// A one-shot certificate read cannot assert live session availability.
    private func confirmDocument(_ auth: CertBundle, pairing: PersistentTokenPairing) {
      guard let held = holderSession, let session = PersistentTokenPairing(pairID: held.pairID),
        case .present(let fingerprint)? = holderCardStatus?.card,
        identityOffer.standing == .confirmed
      else {
        DocumentRegistry.shared.withdrawPhone()
        return
      }
      DocumentRegistry.shared.confirmPhone(
        published: pairing, authentication: auth, session: session, fingerprint: fingerprint)
    }
  }
#endif
