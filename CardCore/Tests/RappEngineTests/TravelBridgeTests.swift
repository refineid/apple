// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

@Suite("Travel disclosure between established peers")
internal struct TravelBridgeTests {
  private static let start = OperationFixture.startMilliseconds
  private static let identifier = OperationFixture.operationIdentifier

  private static func report(_ status: RappCardStatus, on session: LiveSession) throws {
    let report = try session.custodian.reportCardStatus(status)
    #expect(try deliver(report, to: session.requester, at: start) == .cardStatus(status))
  }

  private static func reading(certificate: RappCertificateFingerprint? = nil)
    throws -> (LiveSession, RappTravelResult)
  {
    let pair = try PairedBridges.pair(granting: everyProfile)
    let session = try establishedSession(pair, nowMilliseconds: start)
    let offer = RappCardStatus(
      card: certificate.map(RappCardPresence.present) ?? .absent, reader: .absent,
      signing: .unavailable, travel: true, cardTravel: certificate != nil)
    try report(offer, on: session)
    let request = try #require(RappTravelRequest(fields: .images, certificate: certificate))
    let action = try session.requester.beginTravel(request, operationId: identifier, nowMs: start)
    guard
      case .custodianStep(identifier, .inspectPrerequisites, _) =
        try deliver(action, to: session.custodian, at: start),
      case .custodianStep(identifier, .awaitUserApproval, _) =
        try session.custodian.prerequisitesComplete(operationId: identifier, nowMs: start)
    else { throw DriveFailure(description: "travel requires consent even without a login card") }
    let progress = try #require(RappTravelProgress(accepted: 1, total: 1))
    #expect(
      (try? session.custodian.reportTravel(progress, operationId: identifier, nowMs: start)) == nil)
    let prompt = try session.custodian.reportProgress(operationId: identifier, event: .consentShown)
    #expect(
      try deliver(prompt, to: session.requester, at: start) == .progress(identifier, .consentShown))
    guard
      case .custodianStep(identifier, .executeCardCommand, let approved) =
        try session.custodian.approve(operationId: identifier, approvedAtMs: start)
    else { throw DriveFailure(description: "the holder approved the selected images") }
    #expect(approved.travel == request)
    let count = try session.custodian.reportTravel(progress, operationId: identifier, nowMs: start)
    #expect(
      try deliver(count, to: session.requester, at: start) == .travelProgress(identifier, progress))
    let image = Data([255, 216, 255]) + Data(repeating: 1, count: TravelChunk.block)
    let result = try #require(
      RappTravelResult(
        request: request, portrait: image, signature: nil))
    return (session, result)
  }

  @Test("An absent optional signature and a portrait split across two frames")
  internal func complete() throws {
    let (session, result) = try Self.reading()
    for part in [result, nil] {
      let chunk = try session.custodian.nextTravelFrame(
        part, operationId: Self.identifier, nowMs: Self.start)
      #expect(!chunk.finished)
      #expect(try deliver(chunk.action, to: session.requester, at: Self.start) == .noAction)
    }
    let last = try session.custodian.nextTravelFrame(
      nil, operationId: Self.identifier, nowMs: Self.start)
    #expect(last.finished)
    #expect(
      try deliver(last.action, to: session.requester, at: Self.start)
        == .completed(Self.identifier, .travel(result)))
  }

  @Test("A withdrawal between chunks applies the status before the rejection")
  internal func withdrawal() throws {
    let (session, result) = try Self.reading()
    let first = try session.custodian.nextTravelFrame(
      result, operationId: Self.identifier, nowMs: Self.start)
    _ = try deliver(first.action, to: session.requester, at: Self.start)
    let absent = RappCardStatus(card: .absent, reader: .absent, signing: .unavailable)
    let report = try session.custodian.reportCardStatus(absent)
    #expect(try deliver(report, to: session.requester, at: Self.start) == .cardStatus(absent))
    let rejection = session.custodian.takeTravelWithdrawal()
    #expect(
      try deliver(rejection, to: session.requester, at: Self.start)
        == .terminal(Self.identifier, .unsupportedParameter))
    #expect(session.custodian.takeTravelWithdrawal() == .noAction)
    #expect(
      (try? session.custodian.nextTravelFrame(nil, operationId: Self.identifier, nowMs: Self.start))
        == nil)
  }

  @Test("Only withdrawing the selected offer discards a pending image", arguments: [true, false])
  internal func boundWithdrawal(cardRemoved: Bool) throws {
    let leaf = try #require(RappCertificateFingerprint(certificate: Data("selected".utf8)))
    let (session, result) = try Self.reading(certificate: leaf)
    let bound = RappCardStatus(
      card: .present(leaf), reader: .absent, signing: .unavailable, cardTravel: true)
    try Self.report(bound, on: session)
    #expect(session.custodian.takeTravelWithdrawal() == .noAction)
    let first = try session.custodian.nextTravelFrame(
      result, operationId: Self.identifier, nowMs: Self.start)
    #expect(try deliver(first.action, to: session.requester, at: Self.start) == .noAction)
    let withdrawn = RappCardStatus(
      card: cardRemoved ? .absent : .present(leaf), reader: .absent, signing: .unavailable)
    try Self.report(withdrawn, on: session)
    let rejection = session.custodian.takeTravelWithdrawal()
    let expected: RappTerminalReason = cardRemoved ? .cardError : .unsupportedParameter
    #expect(
      try deliver(rejection, to: session.requester, at: Self.start)
        == .terminal(Self.identifier, expected))
    #expect(
      (try? session.custodian.nextTravelFrame(nil, operationId: Self.identifier, nowMs: Self.start))
        == nil)
  }

  @Test(
    "Crossed reports require the latest rejection and a return cannot revive the read",
    arguments: [true, false])
  internal func crossedReports(restored: Bool) throws {
    let pair = try PairedBridges.pair(granting: everyProfile)
    let session = try establishedSession(pair, nowMilliseconds: Self.start)
    let leaf = try #require(RappCertificateFingerprint(certificate: Data("selected".utf8)))
    let offer = RappCardStatus(
      card: .present(leaf), reader: .attached, signing: .unavailable, cardTravel: true)
    try Self.report(offer, on: session)
    let scan = try #require(RappTravelRequest(fields: .details, certificate: leaf))
    let pending = try session.requester.beginTravel(
      scan, operationId: Self.identifier, nowMs: Self.start)
    try Self.report(
      RappCardStatus(card: .present(leaf), reader: .attached, signing: .unavailable),
      on: session)
    if restored {
      let returned = try session.custodian.reportCardStatus(offer)
      #expect(
        try deliver(returned, to: session.requester, at: Self.start)
          == .sessionClosed(reason: nil, endedOperation: .dropped(Self.identifier)))
    } else {
      try Self.report(
        RappCardStatus(card: .absent, reader: .attached, signing: .unavailable),
        on: session)
      let rejected = try deliver(pending, to: session.custodian, at: Self.start)
      #expect(
        try deliver(rejected, to: session.requester, at: Self.start)
          == .terminal(Self.identifier, .cardError))
    }
  }

  @Test("A status report cannot extend a travel deadline")
  internal func lateStatus() throws {
    let (session, _) = try Self.reading()
    let withdrawn = RappCardStatus(card: .absent, reader: .absent, signing: .unavailable)
    let report = try session.custodian.reportCardStatus(withdrawn)
    let late = Self.start + OperationFixture.maximumLifetimeMilliseconds + 1
    #expect(
      try deliver(report, to: session.requester, at: late)
        == .sessionClosed(reason: nil, endedOperation: .dropped(Self.identifier)))
  }

  @Test("A login-only pairing cannot offer either kind of travel read")
  internal func missingGrant() throws {
    let pair = try PairedBridges.pair(granting: [.authentication])
    #expect(!pair.requester.grantsCardStatus)
    let session = try establishedSession(pair, nowMilliseconds: Self.start)
    let leaf = try #require(RappCertificateFingerprint(certificate: Data("selected".utf8)))
    let both = RappCardStatus(
      card: .present(leaf), reader: .absent, signing: .unavailable, travel: true, cardTravel: true)
    try Self.report(both, on: session)
    for selected in [leaf, nil] {
      let scan = try #require(RappTravelRequest(fields: .details, certificate: selected))
      #expect(throws: RappBindingError.InvalidInput) {
        try session.requester.beginTravel(scan, operationId: Self.identifier, nowMs: Self.start)
      }
    }
  }

  @Test("A deadline stops an approved read before transfer")
  internal func expiry() throws {
    let (session, result) = try Self.reading()
    let late = Self.start + OperationFixture.maximumLifetimeMilliseconds + 1
    let end = try session.custodian.nextTravelFrame(
      result, operationId: Self.identifier, nowMs: late)
    #expect(end.finished)
    #expect(
      try deliver(end.action, to: session.requester, at: Self.start)
        == .terminal(Self.identifier, .operationExpired))
  }
}
