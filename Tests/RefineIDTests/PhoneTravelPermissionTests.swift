// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import Foundation
  import RappEngine
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  @Suite
  @MainActor
  internal struct PhoneTravelPermissionTests {
    private typealias Source = PhoneTravelPermission.Source
    private typealias Attempt = PhoneTravelPermission.Attempt

    private let model: TravelDocumentModel
    private let permission: PhoneTravelPermission

    private let session = UUID()
    private let pairing = Data([1])
    private let fingerprint = RappCertificateFingerprint(certificate: Data([2]))
    private let signature = RemoteTravelResult.fields(for: .signature)
    private let portrait = RemoteTravelResult.fields(for: .portrait)

    internal init() {
      model = TravelDocumentModel(expectedCertificate: nil, registry: DocumentRegistry())
      permission = PhoneTravelPermission(model: model)
    }

    @Test
    internal func onlyLossOfTheSelectedOfferWithdrawsPermission() throws {
      let unbound = try source()
      let leaf = try #require(fingerprint)
      let bound = Source(
        session: session, pairing: pairing, route: unbound.route, certificate: leaf,
        confirmedStream: true)
      let standaloneOnly = RappCardStatus(
        card: .present(leaf), reader: .attached, signing: .unavailable, travel: true)
      let boundOnly = RappCardStatus(
        card: .present(leaf), reader: .attached, signing: .unavailable, cardTravel: true)
      try approveDetails(unbound)
      #expect(!permission.withdrawn(by: standaloneOnly))
      #expect(permission.withdrawn(by: boundOnly))
      try approveDetails(bound)
      #expect(!permission.withdrawn(by: boundOnly))
      #expect(permission.withdrawn(by: standaloneOnly))
      _ = try begin(bound, portrait)
      #expect(permission.withdrawn(by: standaloneOnly))
    }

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

    @Test
    internal func openPassportSuppliesAccessOnlyForItsOwnStandaloneRead() throws {
      model.registry.replace([])
      let target = Source(
        session: session, pairing: pairing, route: model.registry.sessionRoute, certificate: nil,
        confirmedStream: true)
      #expect(try begin(target, .details).passport == nil)
      try primePassport(matched: false)
      #expect(try begin(target, .details).passport == nil)
      try primePassport(matched: true)
      let bound = Source(
        session: session, pairing: pairing, route: target.route,
        certificate: fingerprint, confirmedStream: true)
      #expect(try begin(bound, .details).passport == nil)
      #expect(try begin(source(), .details).passport == nil)
      let first = try begin(target, .details)
      #expect(first.prior == nil && !first.includesImages && !permission.permits(first))
      #expect(permission.approve(first))
      #expect(permission.passportAccess(for: first) != nil)
      let proof = try evidence()
      permission.delivered(first, evidence: proof)
      let next = try begin(target, portrait)
      #expect(next.image == nil && !permission.permits(next))
      #expect(next.passport?.securityObject == proof.securityObject)
      #expect(permission.approve(next))
      #expect(permission.passportAccess(for: next) != nil)
      model.clearAll()
      #expect(!permission.permits(next))
      try primePassport(matched: true)
      #expect(!permission.permits(next))
      let dismissed = try begin(target, .details)
      #expect(dismissed.passport != nil)
      model.clearAll()
      #expect(!permission.approve(dismissed) && permission.passportAccess(for: dismissed) == nil)
      try primePassport(matched: true)
      model.registry.routeMonitor.interrupt()
      model.registry.routeMonitor.beginScan()
      model.registry.replace([])
      #expect(model.openPassport(on: model.registry.sessionRoute) == nil)
    }

    private func primePassport(matched: Bool) throws {
      let proof = try evidence()
      let raw =
        "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
        + "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
      let passport = TravelDocumentData(
        mrzString: raw, parsedMrz: TravelDocumentMrz(rawMrz: raw), faceImage: nil,
        signatureImage: nil, dg7Bytes: nil, dg11Bytes: nil, dg12Bytes: nil,
        sodBytes: proof.securityObject,
        sodIntegrity: TravelDocumentIntegrity(
          algorithm: .sha256, matchedGroups: matched ? [.dg1] : [],
          mismatchedGroups: matched ? [] : [.dg1]),
        dataGroups: [.dg1], dg14Bytes: nil, dg15Bytes: nil,
        chipAuthentication: nil, activeAuthentication: nil)
      model.recordSuccess(
        .init(document: passport, source: .nearField, storedAccess: nil),
        access: proof.access, fallbackSlot: nil,
        antenna: DocumentRegistry.Antenna(in: model.registry))
    }
  }
#endif
