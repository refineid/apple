// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

#if os(iOS) && REFINEID_LOCAL_CARD
  import UIKit
#endif

extension DocumentRegistry {
  /// An uninterrupted selection of the phone antenna, including before any login exists.
  internal struct Antenna: Equatable, Sendable {
    private let route: CardSessionRoute
    private let monitor: CardSessionRoute.Monitor

    internal var isCurrent: Bool { monitor.permits(route) }

    @MainActor
    internal init?(in registry: DocumentRegistry) {
      let selection = registry.sessionRoute
      guard case .antenna = selection, selection.isCurrent(in: registry) else { return nil }
      route = selection
      monitor = registry.routeMonitor
    }

    internal static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.route == rhs.route && lhs.monitor === rhs.monitor
    }

    internal func matches(_ selection: CardSessionRoute) -> Bool {
      route == selection && isCurrent
    }
  }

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

  #if os(iOS) && REFINEID_LOCAL_CARD
    /// One observation supplies the identity and the two independent travel offers.
    internal struct PhoneSelection {
      internal let document: ServedDocument?
      internal let standalone: TravelDocumentReader.ReadSource?
      internal let cardTravel: TravelDocumentReader.ReadSource?
    }

    /// The route generation prevents a request from surviving a reader
    /// insertion even when the same phone registration is still selected.
    internal struct AntennaRegistration: Sendable {
      internal let registration: PrimeStore.Registration
      private let route: CardSessionRoute
      private let monitor: CardSessionRoute.Monitor

      internal var isRouteCurrent: Bool { monitor.permits(route) }

      internal var isCurrent: Bool {
        isRouteCurrent && OrganizationCardStore.kind() == .personal
          && registration.isCurrent
      }

      @MainActor
      fileprivate init?(in registry: DocumentRegistry, on route: CardSessionRoute) {
        guard case .antenna = route, route.isCurrent(in: registry),
          let selected = registry.savedPersonalRegistration, selected.generation != nil,
          route.isCurrent(in: registry)
        else { return nil }
        registration = selected
        self.route = route
        monitor = registry.routeMonitor
      }
    }

    /// Read the selected registration without opening a card session.
    ///
    /// No access number, retry state or signing authority leaves the store.
    internal var savedPersonalRegistration: PrimeStore.Registration? {
      guard UIApplication.shared.isProtectedDataAvailable,
        OrganizationCardStore.kind() == .personal
      else { return nil }
      return PrimeStore.registration
    }

    private static func publicDocument(_ prime: PhoneCardPrime) -> ServedDocument? {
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

  #endif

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
    internal func antennaRegistration(on route: CardSessionRoute) -> AntennaRegistration? {
      guard activationTarget == nil else { return nil }
      return AntennaRegistration(in: self, on: route)
    }

    internal func phoneSelection(on route: CardSessionRoute) -> PhoneSelection? {
      guard UIApplication.shared.isProtectedDataAvailable || route.usesReader else { return nil }
      return phoneSelection(on: route, hasAntenna: SupportedCardTransports.offersNearField) {
        PhoneCardPrime.current
      }
    }

    /// A phone antenna can read another document beside any registered identity.
    ///
    /// An occupied reader serves only the insertion selected in this registry.
    internal func phoneSelection(
      on route: CardSessionRoute, hasAntenna: Bool, selected: () -> PhoneCardPrime?
    ) -> PhoneSelection? {
      guard route.isCurrent(in: self) else { return nil }
      guard activationTarget == nil, !awaitingReaderPublication else {
        return PhoneSelection(
          document: nil, standalone: hasAntenna && !route.usesReader ? .nearField : nil,
          cardTravel: nil)
      }
      switch route {
      case .antenna:
        let prime = selected()
        let document = prime.flatMap(Self.publicDocument)
        guard route.isCurrent(in: self) else { return nil }
        let citizen: Bool
        if case .personal(let identity) = prime {
          citizen = identity.cardNumbering == .citizen
        } else {
          citizen = false
        }
        let antenna: TravelDocumentReader.ReadSource? = hasAntenna ? .nearField : nil
        return PhoneSelection(
          document: document, standalone: antenna,
          cardTravel: citizen && document != nil ? antenna : nil)
      case .reader(let choice):
        guard let slot = bindings.first(where: { $0.value == choice.document }) else { return nil }
        let document = servedReader?.owner == choice ? servedReader?.document : nil
        let kind = documents[choice.document]?.kind
        let source = TravelDocumentReader.ReadSource.readerSlot(slot.key, choice.document)
        let supportsCard =
          kind?.capabilities.supportsCanTravelDocument == true
          && kind?.capabilities.canAuthenticate == true && document != nil
        return PhoneSelection(
          document: document, standalone: kind == .finnishPassport ? source : nil,
          cardTravel: supportsCard ? source : nil)
      case .unavailable:
        return nil
      }
    }

    internal func servedDocument(on route: CardSessionRoute) -> ServedDocument? {
      phoneSelection(on: route)?.document
    }
  #endif
}
