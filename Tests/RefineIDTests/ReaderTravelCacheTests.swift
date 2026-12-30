// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import Testing

@testable import CardCore
@testable import RefineIDTestHost

#if canImport(Darwin)
  import os
#endif

/// Travel cache lookups are unavailable while another suite runs the virtual card.
@Suite(.serialized, SharedDemoStateScope())
@MainActor
internal struct ReaderTravelCacheTests {
  private typealias Reader = TravelDocumentReader
  private let registry = DocumentRegistry()
  private let insertion = LocalInsertion(
    observation: ReaderSlotObservation(
      name: "Reader", state: .validCard, answerToReset: CardAnswers.thalesV51))
  private let leaf = Data("authentication".utf8)
  private let inventory = Data("inventory".utf8)

  private var source: Reader.ReadSource {
    .readerSlot(insertion.slotName, insertion.documentID)
  }

  private func access() throws -> CardAccessNumber {
    let digits = String(repeating: "1", count: CardAccessNumber.digitCount)
    return try #require(CardAccessNumber(digits: digits))
  }

  private func capture(
    groups: [DataGroupNumber] = [.dg1, .dg2, .dg7],
    listed: [DataGroupNumber] = [.dg1, .dg2, .dg7]
  ) -> Reader.Capture {
    let raw =
      "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
      + "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
    let image = TravelDocumentImage(format: .jpeg, bytes: Data([1]))
    let document = TravelDocumentData(
      mrzString: raw, parsedMrz: TravelDocumentMrz(rawMrz: raw),
      faceImage: image, signatureImage: listed.contains(.dg7) ? image : nil,
      dg7Bytes: nil, dg11Bytes: nil, dg12Bytes: nil, sodBytes: inventory,
      sodIntegrity: TravelDocumentIntegrity(
        algorithm: .sha256, matchedGroups: groups, mismatchedGroups: []),
      dataGroups: listed, dg14Bytes: nil, dg15Bytes: nil,
      chipAuthentication: nil, activeAuthentication: nil)
    return Reader.Capture(document: document, terminal: .init(accepted: 10, total: 10))
  }

  private func store(_ capture: Reader.Capture, certificate: Data?) throws -> ReaderAttachment {
    registry.replace([insertion])
    let owner = try #require(registry.travelAttachment(for: source))
    let request = Reader.Request(
      access: try access(), storedAccess: nil, selection: .images,
      expectedCertificate: certificate, expectedSecurityObject: nil, progress: { _ in () })
    _ = try Reader.complete(
      request, capture: capture, source: source, attachment: owner, registry: registry)
    return owner
  }

  @Test
  internal func readerPresentationObservesTheVerifiedCertificateAndRemoval() throws {
    registry.replace([insertion])
    let changed = OSAllocatedUnfairLock(initialState: false)
    let before = withObservationTracking {
      registry.cachedTravelDocument(for: source, expectedCertificate: leaf)
    } onChange: {
      changed.withLock { $0 = true }
    }
    #expect(before == nil)
    let owner = try store(capture(), certificate: leaf)
    #expect(changed.withLock { $0 })
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: leaf) != nil)
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: inventory) == nil)
    #expect(registry.cachedTravelDocument(for: .nearField, expectedCertificate: leaf) == nil)
    try #require(owner.beginReset())
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: leaf) == nil)
    owner.endReset { true }
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: leaf) != nil)
    registry.replace([])
    registry.replace([insertion])
    #expect(owner.cachedCapture(expectedCertificate: leaf) == nil)
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: leaf) == nil)
  }

  @Test
  internal func allListedImagesNeedMatchingDigestsAndOneLiveOwner() throws {
    let groups: [DataGroupNumber] = [.dg1, .dg2]
    let owner = try store(capture(groups: groups), certificate: nil)
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: nil) == nil)
    _ = try store(capture(groups: groups, listed: groups), certificate: nil)
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: nil) != nil)
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: leaf) == nil)
    owner.refused(try access())
    owner.remember(try access())
    #expect(registry.cachedTravelDocument(for: source, expectedCertificate: nil) == nil)
  }

  @Test
  internal func reuseChecksAuthorizationAndReportsTheOriginalTerminalCount() throws {
    let acquired = capture()
    let owner = try store(acquired, certificate: leaf)
    guard
      case .allowStoredCan(let permission) = Reader.attachedCardAutoReadPolicy(
        slotName: insertion.slotName, registry: registry)
    else {
      Issue.record("Expected an eligible insertion")
      return
    }
    let stored = Reader.Payload.storedDetails(permission)
    #expect(stored.selection == Reader.Payload.details.selection)
    let paired = Reader.Payload.requested(.portrait, passport: nil, storedAccess: permission)
    #expect(paired.selection == .portrait)
    let events = OSAllocatedUnfairLock(initialState: [TravelDocumentProgress]())
    var request = Reader.Request(
      access: try access(), storedAccess: permission, selection: paired.selection,
      expectedCertificate: leaf, expectedSecurityObject: inventory,
      progress: { event in events.withLock { $0.append(event) } })
    let manual = try Reader.reuse(request, source: source, attachment: owner, registry: registry)
    #expect(manual == nil)
    request.lease = owner.accessLease
    let reused = try Reader.reuse(request, source: source, attachment: owner, registry: registry)
    let result = try #require(reused)
    #expect(result.storedAccess == permission)
    #expect(result.terminal == acquired.terminal)
    request.cancelled.withLock { $0 = true }
    #expect(throws: Reader.ReadError.communicationInterrupted) {
      try Reader.reuse(request, source: source, attachment: owner, registry: registry)
    }
    #expect(events.withLock { $0 } == [acquired.terminal])
  }

  @Test
  internal func disclosureAndLocalPresentationHaveSeparateLifetimes() throws {
    let owner = try store(capture(), certificate: leaf)
    let request = Reader.Request(
      access: try access(), storedAccess: nil, selection: .images,
      expectedCertificate: leaf, expectedSecurityObject: nil,
      progress: { _ in () }, lease: owner.accessLease, isDisclosure: true)
    let previous = try Reader.reuse(request, source: source, attachment: owner, registry: registry)
    #expect(previous == nil)
    owner.refused(request.access)
    owner.remember(request.access)
    #expect(throws: Reader.ReadError.communicationInterrupted) {
      try Reader.complete(
        request, capture: capture(), source: source, attachment: owner, registry: registry)
    }
    var fresh = request
    fresh.lease = owner.accessLease
    _ = try Reader.complete(
      fresh, capture: capture(), source: source, attachment: owner, registry: registry)
    #expect(owner.cachedCapture(expectedCertificate: leaf) == nil)
  }

  @Test
  internal func anImageCannotUseAnotherInventory() throws {
    let owner = try store(capture(), certificate: leaf)
    let request = Reader.Request(
      access: try access(), storedAccess: nil, selection: .signature,
      expectedCertificate: leaf, expectedSecurityObject: Data("different".utf8),
      progress: { _ in Issue.record("Unexpected progress") }, lease: owner.accessLease)
    #expect(throws: Reader.ReadError.noCardPresent) {
      try Reader.reuse(request, source: source, attachment: owner, registry: registry)
    }
  }
}
