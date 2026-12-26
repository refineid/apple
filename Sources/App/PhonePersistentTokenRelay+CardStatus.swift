// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import os
  import RappEngine
  import UIKit

  extension RappCardStatus.Signing {
    internal static func assessed(
      _ check: PrimedIdentity.SigningCheck?, certificate: Data?
    ) -> Self {
      if check == .initialPin2 { return .pin2ChangeRequired }
      guard check == .eligible, let certificate,
        let leaf = CertBundle(leafDER: certificate, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date())
      else { return .unavailable }
      return .available
    }
  }

  /// The custodian's word on its card (RAPP v26.12.26 §8.4).
  @MainActor
  extension PhonePersistentTokenRelay {
    /// What this phone knows of the reader card it serves.
    internal struct ReaderCard {
      internal var owner: DocumentRegistry.SoleReader?
      /// The card's authentication certificate, once read; nil while no
      /// reader card is present.
      internal var certificate: Data?
      internal var signing: CardPriming.SigningEvidence?
      /// The preparation and certificate read under way, so a second
      /// request waits for it instead of queueing another read.
      internal var preparation: Task<Void, Never>?
      /// Changes whenever the reader card arrives or leaves, so a
      /// certificate read from an earlier card is never taken for the
      /// current one.
      internal var epoch = UUID()
    }

    /// The qualified leaf and card selected together on one uninterrupted offer.
    internal struct SigningOffer: Equatable, Sendable {
      internal let epoch: UUID
      internal let authentication: RappCertificateFingerprint
      internal let signing: RappCertificateFingerprint
      internal let der: Data
      internal let expires: Date
    }

    /// Where the primed card's fingerprint is kept for the locked phone.
    ///
    /// Scope the cached offer to the publication check that authorized it.
    /// After an upgrade the first unlocked read must validate the prime.
    private static var primedFingerprintKey: String {
      let check = PrimedIdentity.ActivationCheck.passed.rawValue
      switch OrganizationCardStore.kind() {
      case .personal:
        return "fi.refineid.rapp.primed-personal-card-fingerprint.\(check)"
      case .organization:
        return "fi.refineid.rapp.primed-organization-card-fingerprint.\(check)"
      }
    }

    /// The card the phone holds now, by the fingerprint of its
    /// authentication certificate; nil while it holds none, or one whose
    /// certificate it has not read yet.
    ///
    /// The reader card's certificate is held in memory. The primed card's
    /// lives in a keychain item that opens only while protected data is
    /// available, so while the phone is locked the primed card last read
    /// stands in for it (CC-70): a session that opens over Bluetooth from
    /// a pocket reports the card the holder can still present. This answers
    /// admission and card presence only; credential use waits for the unlock
    /// (``CustodianUnlockGate``).
    internal var servedCardFingerprint: RappCertificateFingerprint? {
      let route = DocumentRegistry.shared.sessionRoute
      guard route.isCurrent else { return nil }
      if case .reader(let choice) = route {
        guard readerCard.owner == choice else { return nil }
        return readerCard.certificate.flatMap(RappCertificateFingerprint.init(certificate:))
      }
      guard UIApplication.shared.isProtectedDataAvailable else {
        return primedFingerprintWhileLocked
      }
      let primed = (PhoneCardPrime.current?.authenticationCertificate)
        .flatMap(RappCertificateFingerprint.init(certificate:))
      if primedFingerprintWhileLocked != primed {
        primedFingerprintWhileLocked = primed
      }
      return primed
    }

    /// The primed card's fingerprint as last read with protected data
    /// available, which stands in for it while the phone is locked.
    ///
    /// Kept in the app's defaults, which open after the first unlock, so it
    /// survives the relaunch iOS makes for a Bluetooth event while the phone
    /// stays locked (CC-70).
    private var primedFingerprintWhileLocked: RappCertificateFingerprint? {
      get {
        UserDefaults.standard.data(forKey: Self.primedFingerprintKey)
          .flatMap(RappCertificateFingerprint.init(stored:))
      }
      set {
        if let newValue {
          UserDefaults.standard.set(newValue.storedBytes, forKey: Self.primedFingerprintKey)
        } else {
          UserDefaults.standard.removeObject(forKey: Self.primedFingerprintKey)
        }
      }
    }

    /// Which card the phone holds, and whether a contact card reader is
    /// connected to it (§8.4 items 1 and 2).
    ///
    /// The card is present while the phone holds one whose authentication
    /// certificate is known, so the requester can tell which card it is; an
    /// NFC card the holder added stays present whether or not a reader is
    /// connected. An operation the card did not answer changes nothing here.
    internal var cardStatus: RappCardStatus {
      let reader: RappCardReader = CardPresence.shared.isReaderConnected ? .attached : .absent
      guard let fingerprint = servedCardFingerprint else {
        return RappCardStatus(card: .absent, reader: reader, signing: .unavailable)
      }
      return RappCardStatus(
        card: .present(fingerprint), reader: reader, signing: signingAvailability(for: fingerprint))
    }

    internal var signingOffer: SigningOffer? {
      guard let authentication = servedCardFingerprint,
        signingAvailability(for: authentication) == .available
      else { return nil }
      let der =
        DocumentRegistry.shared.sessionRoute.usesReader
        ? readerCard.signing?.certificate : PhoneCardPrime.current?.signatureCertificate
      guard let der, let signing = RappCertificateFingerprint(certificate: der),
        let leaf = CertBundle(leafDER: der, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date())
      else { return nil }
      return SigningOffer(
        epoch: readerCard.epoch, authentication: authentication,
        signing: signing, der: der, expires: leaf.validity.upperBound)
    }

    private func signingAvailability(for fingerprint: RappCertificateFingerprint)
      -> RappCardStatus.Signing
    {
      if refusedSigningLeaf == fingerprint { return .unavailable }
      if DocumentRegistry.shared.sessionRoute.usesReader {
        return .assessed(readerCard.signing?.check, certificate: readerCard.signing?.certificate)
      }
      guard UIApplication.shared.isProtectedDataAvailable, let prime = PhoneCardPrime.current,
        RappCertificateFingerprint(certificate: prime.authenticationCertificate) == fingerprint
      else { return .unavailable }
      switch prime {
      case .personal(let identity):
        return .assessed(identity.signingCheck, certificate: identity.signatureCertDER)
      case .organization:
        // CardPriming.storeOrganization stores a leaf only after live publication.
        return .assessed(.eligible, certificate: prime.signatureCertificate)
      }
    }

    internal func withdrawSigning(_ offer: SigningOffer) {
      guard signingOffer == offer else { return }
      refusedSigningLeaf = offer.authentication
      reportCardStatus()
    }

    private func scheduleSigningExpiry() {
      signingExpiry?.cancel()
      guard let offer = signingOffer else { return }
      let delay = max(0, offer.expires.timeIntervalSinceNow)
      signingExpiry = Task { [weak self] in
        do {
          try await Task.sleep(for: .seconds(delay))
        } catch { return }
        self?.reportCardStatus()
      }
    }

    /// Tells every open session which card the phone holds and whether a
    /// reader is connected to it, each one when that changed since the
    /// session was last told (§8.4 item 1, CC-61, CC-81).
    internal func reportCardStatus() {
      tell(cardStatus, sessions.values.filter(\.isEstablished))
    }

    /// Tells `session` which card the phone holds and whether a reader is
    /// connected to it, when that changed since it was last told.
    internal func reportCardStatus(to session: ServedSession) {
      tell(cardStatus, [session])
    }

    private func tell(_ status: RappCardStatus, _ targets: [ServedSession]) {
      if !targets.isEmpty { scheduleSigningExpiry() }
      let due = Set(cardReports.sessions(toTell: status, among: targets.map(\.identifier)))
      for session in targets where due.contains(session.identifier) {
        let coordinator = session.coordinator
        Task {
          do {
            try await coordinator.reportCardStatus(status)
          } catch {
            #if DEBUG
              DevErrorLog.report(
                "card.status not sent: \(DevErrorLog.reason(error))", source: .app)
            #endif
          }
        }
      }
    }

    /// A reader card or a prime arrived or left: every requester hears which
    /// card the phone holds now, and a PIN 1 held for another card ends
    /// (§11 item 2).
    internal func cardAvailabilityChanged() {
      readerCard.epoch = UUID()
      refusedSigningLeaf = nil
      if readerCard.owner != DocumentRegistry.shared.soleReader {
        readerCard.owner = nil
        readerCard.certificate = nil
        readerCard.signing = nil
      }
      HeldPin1.shared.keep(onlyFor: servedCardFingerprint)
      reportCardStatus()
      if DocumentRegistry.shared.sessionRoute.usesReader {
        prepareReaderCard()
      } else {
        Task { await RappReaderSessionHolder.shared.cardLeft() }
      }
    }

    /// Opens the reader card's session and selects the application ahead
    /// of the first request while a requester is connected, and reads the
    /// card's authentication certificate once, so `card.status` can name
    /// the card.
    ///
    /// Both run on the reader holder's chain, between the card exchanges
    /// the operations make, and command no PIN; one preparation runs at a
    /// time, and a card that changed meanwhile is prepared once it is done.
    internal func prepareReaderCard() {
      let route = DocumentRegistry.shared.sessionRoute
      guard !sessions.isEmpty, case .reader(let choice) = route, route.isCurrent,
        readerCard.preparation == nil
      else { return }
      let epoch = readerCard.epoch
      readerCard.preparation = Task {
        await RappReaderSessionHolder.shared.prepare(choice)
        if readerCard.owner != choice, route.isCurrent {
          let evidence = OSAllocatedUnfairLock<CardPriming.SigningEvidence?>(initialState: nil)
          let outcome = await RappCardRoute.$current.withValue(route) {
            await RappCardExecutor.readCertificate(
              cardAccessNumber: nil
            ) { value in evidence.withLock { $0 = value } }
          }
          if case .result(let certificate) = outcome {
            readerCertificateRead(
              certificate, signing: evidence.withLock { $0 }, epoch: epoch, choice: choice)
          }
        }
        readerCard.preparation = nil
        if epoch != readerCard.epoch {
          prepareReaderCard()
        }
      }
    }

    /// Takes the certificate read from the reader card present since
    /// `epoch`; one read from an earlier card is dropped.
    private func readerCertificateRead(
      _ certificate: Data,
      signing: CardPriming.SigningEvidence?,
      epoch: UUID,
      choice: DocumentRegistry.SoleReader
    ) {
      guard epoch == readerCard.epoch, DocumentRegistry.shared.accepts(choice) else { return }
      readerCard.owner = choice
      readerCard.certificate = certificate
      readerCard.signing = signing
      reportCardStatus()
    }
  }
#endif
