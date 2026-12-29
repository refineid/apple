// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @Suite
  @MainActor
  internal struct PhoneTravelPermissionTests {
    private typealias Source = PhoneTravelPermission.Source
    private typealias Attempt = PhoneTravelPermission.Attempt

    private let permission = PhoneTravelPermission()
    private let session = UUID()
    private let pairing = Data([1])
    private let fingerprint = RappCertificateFingerprint(certificate: Data([2]))
    private let signature = RemoteTravelResult.fields(for: .signature)
    private let portrait = RemoteTravelResult.fields(for: .portrait)

    #if os(iOS)
      @Test("An NFC scanner follows the selected card and can scan a passport on its own")
      internal func antennaTravelOffer() throws {
        let serial = try #require(ChipSerial(value: "XA1234567"))
        let leaf = Data("synthetic".utf8)
        let organization = try #require(
          OrganizationPrime(
            certificate: leaf, issuer: nil, signatureCertificate: nil,
            chipSerial: serial, activationCheck: .passed))
        let registry = DocumentRegistry()
        registry.replace([])
        let route = registry.sessionRoute
        func offered(_ prime: PhoneCardPrime?) -> Bool {
          registry.phoneSelection(on: route, hasAntenna: true, selected: { prime })?.travel != nil
        }
        var first = true
        let selection = registry.phoneSelection(on: route, hasAntenna: true) {
          defer { first = false }
          return first ? .organization(organization) : nil
        }
        #expect(selection != nil && selection?.travel == nil)
        #expect(!first)
        #expect(!offered(.organization(organization)))
        #expect(offered(nil))
        #expect(
          registry.phoneSelection(on: route, hasAntenna: false, selected: { nil })?.travel == nil)
        let profiles: [CredentialReferenceSet?] = [.citizen, .estonian2018, .estonian2025, nil]
        for profile in profiles {
          let personal = try #require(
            PrimedIdentity(
              can: "123456", certificate: leaf, issuer: nil, chipSerial: serial,
              activationCheck: .passed, cardNumbering: profile))
          #expect(offered(.personal(personal)) == (profile == .citizen))
        }
        registry.routeMonitor.interrupt()
        #expect(!offered(nil))
      }

      @Test("An occupied reader cannot fall back to the phone antenna")
      internal func readerTravelOffer() {
        let registry = DocumentRegistry()
        func insert(_ atr: Data) -> CardSessionRoute {
          let observation = ReaderSlotObservation(
            name: "Reader", state: .validCard, answerToReset: atr)
          registry.replace([LocalInsertion(observation: observation)])
          return registry.sessionRoute
        }
        let passport = insert(TravelDocumentSlotsTests.passportATR)
        #expect(registry.phoneSelection(on: passport)?.travel?.slotName == "Reader")
        let organization = insert(TravelDocumentSlotsTests.organizationATR)
        #expect(organization.usesReader)
        #expect(registry.phoneSelection(on: passport) == nil)
        #expect(
          registry.phoneSelection(on: organization, hasAntenna: true, selected: { nil })?.travel
            == nil)
        _ = insert(TravelDocumentSlotsTests.passportATR)
        #expect(registry.phoneSelection(on: passport) == nil)
      }
    #endif

    @Test
    internal func eachImageNeedsTheExactMaskAndTheVerifiedInventory() throws {
      let target = try source()
      #expect(RappTravelRequest.Fields.details.rawValue == 4_092)
      #expect(portrait.rawValue == 1_793)
      #expect(signature.rawValue == 1_794)
      let proof = try evidence()
      try approveDetails(target)
      let photo = try begin(target, portrait)
      #expect(photo.image == .portrait)
      #expect(photo.payload?.expectedSecurityObject == proof.securityObject)
      #expect(!permission.permits(photo))
      #expect(permission.approve(photo))
      permission.delivered(photo, evidence: proof)
      let mark = try begin(target, signature)
      #expect(mark.image == .signature)
      #expect(permission.approve(mark))
      permission.delivered(mark, evidence: .init(access: proof.access, securityObject: Data([9])))
      #expect(try begin(target, portrait).image == nil)
    }

    @Test
    internal func unrelatedMasksReplaceThePreviousGrant() throws {
      let target = try source()
      let others: [RappTravelRequest.Fields] = [
        .details, .all, .images, .portrait, .signature, portrait.union(.signature),
        signature.union(RappTravelDetail.surname.selection),
      ]
      for mask in others {
        try approveDetails(target)
        let other = try begin(target, mask)
        #expect(other.prior == nil)
        #expect(try begin(target, portrait).image == nil)
      }
    }

    @Test
    internal func aDifferentPeerSessionBindingOrInsertionRequiresFreshConsent() throws {
      let target = try source()
      let others = [
        Source(
          session: UUID(), pairing: pairing, route: target.route, certificate: nil,
          confirmedStream: true),
        Source(
          session: session, pairing: Data([3]), route: target.route, certificate: nil,
          confirmedStream: true),
        Source(
          session: session, pairing: pairing, route: target.route, certificate: fingerprint,
          confirmedStream: true),
        try source(),
      ]
      for changed in others {
        try approveDetails(target)
        #expect(try begin(changed, portrait).image == nil)
        #expect(try begin(target, portrait).image == nil)
      }
      let bound = Source(
        session: session, pairing: pairing, route: target.route, certificate: fingerprint,
        confirmedStream: true)
      try approveDetails(bound)
      #expect(try begin(bound, signature).image == .signature)
      try approveDetails(bound)
      #expect(try begin(target, portrait).image == nil)
    }

    @Test
    internal func builtInAntennaNeverOffersOrRetainsPermission() throws {
      let target = Source(
        session: session, pairing: pairing, route: .antenna(UUID()), certificate: fingerprint,
        confirmedStream: true)
      let initial = try begin(target, .details)
      #expect(!initial.includesImages)
      #expect(permission.approve(initial))
      permission.delivered(initial, evidence: try evidence())
      #expect(try begin(target, signature).image == nil)
    }

    @Test
    internal func aQueuedBluetoothWriteCannotEstablishPermission() throws {
      let target = Source(
        session: session, pairing: pairing, route: try source().route,
        certificate: nil, confirmedStream: false)
      let initial = try begin(target, .details)
      #expect(!initial.includesImages)
      #expect(permission.approve(initial))
      permission.delivered(initial, evidence: try evidence())
      #expect(try begin(target, portrait).image == nil)
    }

    @Test
    internal func neitherAccessNorApprovalAloneGrantsImages() throws {
      let target = try source()
      let entered = try begin(target, .details)
      permission.delivered(entered, evidence: try evidence())
      #expect(try begin(target, portrait).image == nil)
      let approved = try begin(target, .details)
      #expect(permission.approve(approved))
      #expect(try begin(target, portrait).image == nil)
      permission.delivered(approved, evidence: try evidence())
      #expect(try begin(target, signature).image == nil)
    }

    @Test
    internal func rejectionBeforeBeginRetiresOnlyTheAffectedSession() throws {
      let target = try source()
      try approveDetails(target)
      permission.cancel(session: UUID(), operation: nil)
      #expect(try begin(target, portrait).image == .portrait)
      try approveDetails(target)
      permission.cancel(session: session, operation: nil)
      #expect(try begin(target, portrait).image == nil)
    }

    @Test
    internal func interruptionDuringDeliveryCannotRestoreConsent() throws {
      let target = try source()
      for mask in [RappTravelRequest.Fields.details, portrait] {
        try approveDetails(target)
        let action = try begin(target, mask)
        #expect(permission.approve(action))
        permission.cancel(session: session, operation: action.operation)
        #expect(!permission.permits(action))
        permission.delivered(action, evidence: try evidence())
        #expect(try begin(target, signature).image == nil)
      }
      try approveDetails(target)
      permission.interruptReader()
      #expect(try begin(target, portrait).image == nil)
      try approveDetails(target)
      permission.cancel(session: session, operation: nil)
      #expect(try begin(target, portrait).image == nil)
      try approveDetails(target)
      let photo = try begin(target, portrait)
      #expect(permission.approve(photo))
      permission.reset()
      permission.delivered(photo, evidence: try evidence())
      #expect(try begin(target, signature).image == nil)
    }

    private func source() throws -> Source {
      let registry = DocumentRegistry()
      registry.replace([DocumentRegistryTests.antenna("USB")])
      let reader = try #require(registry.soleReader)
      return Source(
        session: session, pairing: pairing, route: .reader(reader), certificate: nil,
        confirmedStream: true)
    }

    private func begin(_ target: Source, _ fields: RappTravelRequest.Fields) throws -> Attempt {
      var identifier = UUID().uuid
      let bytes = withUnsafeBytes(of: &identifier) { Data($0) }
      let operation = try #require(RappOperationIdentifier(bytes))
      return permission.begin(target, operation: operation, fields: fields)
    }

    private func evidence() throws -> PhoneTravelPermission.Evidence {
      let access = try #require(
        CardAccessNumber(digits: String(repeating: "0", count: CardAccessNumber.digitCount)))
      return .init(access: access, securityObject: Data([1, 2, 3]))
    }

    private func approveDetails(_ target: Source) throws {
      let initial = try begin(target, .details)
      #expect(initial.includesImages)
      #expect(permission.approve(initial))
      permission.delivered(initial, evidence: try evidence())
      permission.cancel(session: session, operation: initial.operation)
    }
  }
#endif
