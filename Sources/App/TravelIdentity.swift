// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  /// Evidence captured with the displayed name.
  ///
  /// Neither the name nor the
  /// number printed on the card can identify a chip.
  internal struct TravelIdentity {
    internal enum Source {
      #if REFINEID_LOCAL_CARD
        case antenna(DocumentRegistry.AntennaRegistration)
      #endif
      case demonstration(UUID, nearField: Bool)
      case nameOnly
      case reader(TravelTab, Data)
    }

    /// Tie SwiftUI state to the actual insertion or saved registration.
    internal enum HomeID: Hashable {
      case insertion(DocumentID, Data)
      case registration(UUID)
    }

    internal let identifier = UUID()
    internal let name: String
    internal let source: Source

    internal var homeID: HomeID {
      switch source {
      #if REFINEID_LOCAL_CARD
        case .antenna(let selection):
          .registration(selection.registration.generation ?? identifier)
      #endif
      case .reader(let tab, let certificate):
        .insertion(tab.documentID, certificate)
      case .demonstration(let sourceID, _):
        .registration(sourceID)
      case .nameOnly:
        .registration(identifier)
      }
    }

    internal var leaf: Data? {
      switch source {
      #if REFINEID_LOCAL_CARD
        case .antenna(let selection):
          selection.registration.certificate
      #endif
      case .reader(_, let certificate):
        certificate
      case .demonstration, .nameOnly:
        nil
      }
    }

    @MainActor internal var isCurrent: Bool {
      switch source {
      #if REFINEID_LOCAL_CARD
        case .antenna(let selection):
          selection.isCurrent
      #endif
      case .reader(let tab, _):
        DocumentRegistry.shared.bindings[tab.slotName] == tab.documentID
          && DocumentRegistry.shared.soleReader?.document == tab.documentID
      case .demonstration(let sourceID, _):
        DemoMode.shared.isActive && DemoMode.shared.sourceID == sourceID
      case .nameOnly:
        true
      }
    }

    #if REFINEID_LOCAL_CARD
      /// Local and paired travel reads must observe the same registration across lookup.
      internal static func accessNumber(for selection: DocumentRegistry.AntennaRegistration)
        -> CardAccessNumber?
      {
        guard selection.isCurrent, let number = CardCredentialStore.cardAccessNumber(),
          selection.isCurrent
        else { return nil }
        return number
      }
    #endif

    /// Keep the certificate spelling when the machine-readable zone transliterates it.
    internal static func displayName(certificate: Data, fallback: String) -> String {
      guard let facts = CertificateFacts(der: certificate),
        DistinguishedName.holderLine(inName: facts.subjectName) == fallback,
        DistinguishedName.organizationName(inName: facts.subjectName) == nil,
        let given = DistinguishedName.givenName(inName: facts.subjectName),
        let family = DistinguishedName.surname(inName: facts.subjectName)
      else { return fallback }
      return given + " " + family
    }

    @MainActor
    internal static func saved(name: String) -> Self {
      if DemoMode.shared.isActive { return demonstration(name: name) }
      #if REFINEID_LOCAL_CARD
        let registry = DocumentRegistry.shared
        if let selected = registry.antennaRegistration(on: registry.sessionRoute),
          selected.registration.numbering == .citizen,
          DistinguishedName.holderLine(fromCertificate: selected.registration.certificate) == name
        {
          return Self(
            name: displayName(certificate: selected.registration.certificate, fallback: name),
            source: .antenna(selected))
        }
      #endif
      return Self(name: name, source: .nameOnly)
    }

    @MainActor
    internal static func reader(name: String, document: DocumentID, leaf: Data?) -> Self {
      guard let leaf, !leaf.isEmpty,
        let insertion = DocumentRegistry.shared.insertions.values.first(where: { entry in
          entry.documentID == document
        }),
        let tab = TravelTab.from(insertion: insertion, printedSerial: nil, documentNumber: nil),
        tab.supportsCanTravelDocument
      else { return Self(name: name, source: .nameOnly) }
      return Self(name: displayName(certificate: leaf, fallback: name), source: .reader(tab, leaf))
    }

    @MainActor
    internal static func demonstration(name: String) -> Self {
      let demo = DemoMode.shared
      guard demo.isActive, demo.state.card.profile == .finnishCitizen,
        demo.state.card.cardPresent, demo.holderName == name
      else { return Self(name: name, source: .nameOnly) }
      return Self(
        name: TravelSummary.sample.details.heading,
        source: .demonstration(demo.sourceID, nearField: demo.state.card.transport == .nearField))
    }
  }
#endif
