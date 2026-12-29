// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  extension PhoneTravelPermissionTests {
    @Test("Standalone NFC can scan a separate passport beside an organization identity")
    internal func antennaTravelOffer() throws {
      let serial = try #require(ChipSerial(value: "XA1234567"))
      let leaf = try MockCardCertificate.makeCertificate()
      let expected = try #require(RappCertificateFingerprint(certificate: leaf))
      let organization = try #require(
        OrganizationPrime(
          certificate: leaf, issuer: nil, signatureCertificate: nil,
          chipSerial: serial, activationCheck: .passed))
      let registry = DocumentRegistry()
      registry.replace([])
      let route = registry.sessionRoute
      var first = true
      let selection = registry.phoneSelection(on: route, hasAntenna: true) {
        defer { first = false }
        return first ? .organization(organization) : nil
      }
      #expect(!first)
      #expect(selection?.document?.certificates.auth?.leafDER == leaf)
      #expect(selection?.travelSource(matching: nil) != nil)
      #expect(selection?.travelSource(matching: expected) == nil)
      #expect(selection?.cardTravel == nil)
      let empty = registry.phoneSelection(on: route, hasAntenna: true) { nil }
      #expect(empty?.standalone != nil && empty?.cardTravel == nil)
      registry.routeMonitor.interrupt()
      #expect(registry.phoneSelection(on: route, hasAntenna: true, selected: { nil }) == nil)
    }

    @Test("Only a supported NFC registration with its matching leaf offers card travel")
    internal func registeredProfileDeterminesCardTravel() throws {
      let serial = try #require(ChipSerial(value: "XA1234567"))
      let leaf = try MockCardCertificate.makeCertificate()
      let expected = try #require(RappCertificateFingerprint(certificate: leaf))
      let other = try #require(RappCertificateFingerprint(certificate: Data("other".utf8)))
      let registry = DocumentRegistry()
      registry.replace([])
      let route = registry.sessionRoute
      let profiles: [CredentialReferenceSet?] = [.citizen, .estonian2018, .estonian2025, nil]
      for profile in profiles {
        let personal = try #require(
          PrimedIdentity(
            can: String(repeating: "0", count: CardAccessNumber.digitCount),
            certificate: leaf, issuer: nil, chipSerial: serial,
            activationCheck: .passed, cardNumbering: profile))
        let offered = registry.phoneSelection(on: route, hasAntenna: true) { .personal(personal) }
        #expect(offered?.standalone != nil)
        #expect((offered?.travelSource(matching: expected) != nil) == (profile == .citizen))
        #expect(offered?.travelSource(matching: other) == nil)
        let offline = registry.phoneSelection(on: route, hasAntenna: false) {
          .personal(personal)
        }
        #expect(offline?.standalone == nil && offline?.cardTravel == nil)
      }
    }

    @Test("An occupied reader cannot fall back to the phone antenna")
    internal func readerTravelOffer() throws {
      let registry = DocumentRegistry()
      func insert(_ atr: Data) -> CardSessionRoute {
        let observation = ReaderSlotObservation(
          name: "Reader", state: .validCard, answerToReset: atr)
        registry.replace([LocalInsertion(observation: observation)])
        return registry.sessionRoute
      }
      let passport = insert(CardAnswers.passport)
      let scan = registry.phoneSelection(on: passport)
      #expect(scan?.standalone?.slotName == "Reader")
      #expect(scan?.cardTravel == nil)
      let organization = insert(CardAnswers.idMe)
      #expect(organization.usesReader)
      #expect(registry.phoneSelection(on: passport) == nil)
      let leaf = try MockCardCertificate.makeCertificate()
      let document = try #require(
        DocumentRegistry.ServedDocument(authentication: leaf, signing: nil, check: nil))
      registry.remember(document, for: try #require(registry.soleReader))
      let blocked = registry.phoneSelection(on: organization, hasAntenna: true) { nil }
      #expect(blocked?.document != nil)
      #expect(blocked?.standalone == nil && blocked?.cardTravel == nil)
      let citizen = insert(CardAnswers.thalesV51Contactless)
      #expect(registry.phoneSelection(on: citizen)?.cardTravel == nil)
      registry.remember(document, for: try #require(registry.soleReader))
      let selected = registry.phoneSelection(on: citizen)
      #expect(selected?.standalone == nil)
      #expect(selected?.cardTravel?.slotName == "Reader")
      _ = insert(CardAnswers.passport)
      #expect(registry.phoneSelection(on: passport) == nil)
      #expect(registry.phoneSelection(on: citizen) == nil)
    }
  }
#endif
