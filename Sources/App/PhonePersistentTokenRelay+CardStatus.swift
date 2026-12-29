// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD
  import CardCore
  import Foundation
  import os
  import RappEngine
  import UIKit

  extension DocumentRegistry.PhoneSelection {
    /// Resolve only the requested source, even if the other offer uses the same antenna.
    internal func travelSource(matching expected: RappCertificateFingerprint?)
      -> TravelDocumentReader.ReadSource?
    {
      guard let expected else { return standalone }
      guard let leaf = document?.certificates.auth?.leafDER,
        RappCertificateFingerprint(certificate: leaf) == expected
      else { return nil }
      return cardTravel
    }
  }

  extension RappCardStatus.Signing {
    internal static func assessed(
      _ check: PrimedIdentity.SigningCheck?, certificate: Data?
    ) -> Self {
      if check == .onDemand, certificate == nil { return .onDemand }
      if check == .initialPin2 { return .pin2ChangeRequired }
      guard check == .eligible, let certificate,
        let leaf = CertBundle(leafDER: certificate, issuerDER: nil, role: .qualifiedSignature),
        leaf.isCurrent(at: Date())
      else { return .unavailable }
      return .available
    }
  }

  /// The custodian's word on its card (RAPP v26.12.29 §8.4).
  @MainActor
  extension PhonePersistentTokenRelay {
    /// The qualified leaf and card selected together on one uninterrupted offer.
    internal struct SigningOffer: Equatable, Sendable {
      internal let epoch: UUID
      internal let authentication: RappCertificateFingerprint
      internal let signing: RappCertificateFingerprint
      internal let der: Data
      internal let expires: Date
      internal let deferred: DeferredSigning?

      internal var stillSelected: Bool {
        guard let deferred else { return true }
        return expires >= Date() && deferred.isCurrent
      }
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
      let registry = DocumentRegistry.shared
      let route = registry.sessionRoute
      return fingerprint(on: route, document: registry.servedDocument(on: route))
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

    /// A scanner offer is usable only while the holder can approve this selection.
    private var canShowTravel: Bool {
      !scannerSuspended && UIApplication.shared.applicationState == .active
        && UIApplication.shared.isProtectedDataAvailable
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
      let registry = DocumentRegistry.shared
      let route = registry.sessionRoute
      let selection = registry.phoneSelection(on: route)
      let canRead = canShowTravel && route.isCurrent
      let travel = canRead && selection?.standalone != nil
      guard let fingerprint = fingerprint(on: route, document: selection?.document) else {
        return RappCardStatus(
          card: .absent, reader: reader, signing: .unavailable, travel: travel)
      }
      return RappCardStatus(
        card: .present(fingerprint), reader: reader,
        signing: signingAvailability(for: fingerprint, document: selection?.document),
        travel: travel, cardTravel: canRead && selection?.cardTravel != nil)
    }

    internal var signingOffer: SigningOffer? {
      let registry = DocumentRegistry.shared
      guard let document = registry.servedDocument(on: registry.sessionRoute),
        let auth = document.certificates.auth,
        let authentication = RappCertificateFingerprint(certificate: auth.leafDER),
        refusedSigningLeaf != authentication,
        let leaf = document.certificates.signing.first, leaf.isCurrent(at: Date()),
        let signing = RappCertificateFingerprint(certificate: leaf.leafDER)
      else { return nil }
      return SigningOffer(
        epoch: cardEpoch, authentication: authentication,
        signing: signing, der: leaf.leafDER, expires: leaf.validity.upperBound, deferred: nil)
    }

    private func fingerprint(
      on route: CardSessionRoute, document: DocumentRegistry.ServedDocument?
    ) -> RappCertificateFingerprint? {
      guard route.isCurrent else { return nil }
      if !route.usesReader, !UIApplication.shared.isProtectedDataAvailable {
        return primedFingerprintWhileLocked
      }
      let fingerprint = document?.certificates.auth.flatMap { auth in
        RappCertificateFingerprint(certificate: auth.leafDER)
      }
      if !route.usesReader, primedFingerprintWhileLocked != fingerprint {
        primedFingerprintWhileLocked = fingerprint
      }
      return fingerprint
    }

    internal func offersTravel(
      on route: CardSessionRoute, matching expected: RappCertificateFingerprint?
    ) -> Bool {
      guard canShowTravel, let selection = DocumentRegistry.shared.phoneSelection(on: route)
      else { return false }
      return selection.travelSource(matching: expected) != nil
    }

    private func signingAvailability(
      for fingerprint: RappCertificateFingerprint, document: DocumentRegistry.ServedDocument?
    ) -> RappCardStatus.Signing {
      guard refusedSigningLeaf != fingerprint, let document,
        let auth = document.certificates.auth,
        RappCertificateFingerprint(certificate: auth.leafDER) == fingerprint
      else { return .unavailable }
      if document.signingCheck == .onDemand, deferredSigning == nil { return .unavailable }
      return .assessed(
        document.signingCheck, certificate: document.certificates.signing.first?.leafDER)
    }

    internal func withdrawSigning(_ offer: SigningOffer) {
      guard accepts(offer) else { return }
      if let deferred = offer.deferred {
        refuse(deferred, initialPin2: false)
        return
      }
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

    /// Recounting the same source when the app returns to the foreground
    /// leaves an in-flight tap and the requester's selection intact.
    internal func reportCardStatus() {
      let route = DocumentRegistry.shared.sessionRoute
      let origin = SigningOrigin(
        route: route,
        generation: route.usesReader ? nil : PrimeStore.registration?.generation,
        authentication: servedCardFingerprint)
      let routeChanged = signingOrigin?.route != route
      let changed = origin != signingOrigin
      if changed {
        signingOrigin = origin
        cardEpoch = UUID()
        refusedSigningLeaf = nil
      }
      let status = cardStatus
      let previous = previousSigningStatus
      if changed || previous?.signing != status.signing {
        signingLifetime.revoke()
        let withdrewCard: Bool
        if changed, let previous, case .present = previous.card {
          withdrewCard = true
        } else {
          withdrewCard = false
        }
        for session in sessions.values {
          session.revokeScs(signingLifetime, withdrewCard: withdrewCard)
        }
        signingLifetime = SigningLifetime()
      }
      previousSigningStatus = status
      let targets = sessions.values.filter(\.isEstablished)
      if changed, let previous {
        let interruption = status.interruptingOffers(after: previous, routeChanged: routeChanged)
        if interruption != status { tell(interruption, targets) }
      }
      tell(status, targets)
    }

    /// The new session is established before it is added to the report set.
    internal func reportCardStatus(to session: ServedSession) {
      reportCardStatus()
      tell(cardStatus, [session])
    }

    private func tell(_ status: RappCardStatus, _ targets: [ServedSession]) {
      if !targets.isEmpty { scheduleSigningExpiry() }
      let due = Set(cardReports.sessions(toTell: status, among: targets.map(\.identifier)))
      for session in targets where due.contains(session.identifier) {
        session.sendStatus(status)
      }
      if TravelDisclosure.shared.phone.withdrawn(by: status) {
        TravelDisclosure.shared.endPresentation()
      }
    }

    /// A reader card or a prime arrived or left: every requester hears which
    /// card the phone holds now, and a PIN 1 held for another card ends
    /// (§11 item 2).
    internal func cardAvailabilityChanged() {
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
        readerPreparation == nil
      else { return }
      let epoch = cardEpoch
      readerPreparation = Task {
        await RappReaderSessionHolder.shared.prepare(choice)
        if route.isCurrent, DocumentRegistry.shared.servedDocument(on: route) == nil {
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
        readerPreparation = nil
        if epoch != cardEpoch {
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
      guard epoch == cardEpoch,
        let document = DocumentRegistry.ServedDocument(
          authentication: certificate, signing: signing?.certificate, check: signing?.check)
      else { return }
      DocumentRegistry.shared.remember(document, for: choice)
      reportCardStatus()
    }
  }
#endif
