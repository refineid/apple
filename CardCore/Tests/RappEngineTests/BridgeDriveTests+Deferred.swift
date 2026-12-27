// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

extension BridgeDriveTests {
  @Test("Only the live signing read can select the leaf, without approval or a PIN")
  internal func selectAfterExpiredRead() throws {
    let session = try establishedSession(
      try PairedBridges.pair(granting: everyProfile), nowMilliseconds: Self.start)
    let first = OperationFixture.operationIdentifier
    let second = OperationFixture.otherOperation
    let late = Self.start + Self.lifetime + Self.tick
    for (identifier, time) in [(first, Self.start), (second, late)] {
      let request = try session.requester.beginReadCertificate(
        operationId: identifier, signatureCertificate: true, localStartMs: time,
        expiresAfterMs: Self.lifetime)
      _ = try deliver(request, to: session.custodian, at: time)
      guard
        case .custodianStep(identifier, .executeSafeRead, _) = try session.custodian
          .prerequisitesComplete(operationId: identifier, nowMs: time)
      else { throw DriveFailure(description: "certificate discovery must be a safe read") }
      if identifier == first {
        let expiry = try session.custodian.advanceSigningRead(
          operationId: first, nowMs: late, certificate: nil)
        #expect(!expiry.accepted)
        #expect(
          try deliver(expiry.action, to: session.requester, at: late)
            == .terminal(first, .operationExpired))
      }
    }
    let leaf = OperationFixture.certificate
    let stale = try session.custodian.advanceSigningRead(
      operationId: first, nowMs: late, certificate: leaf)
    #expect(!stale.accepted && stale.action == .noAction)
    let current = try session.custodian.advanceSigningRead(
      operationId: second, nowMs: late, certificate: leaf)
    #expect(current.accepted)
    #expect(
      try deliver(current.action, to: session.requester, at: late)
        == .completed(second, .certificate(leaf)))
  }

  @Test("The deferred signing read can expire while waiting for the card")
  internal func deadlineDuringDeferredRead() throws {
    let session = try establishedSession(
      try PairedBridges.pair(granting: everyProfile), nowMilliseconds: Self.start)
    let identifier = OperationFixture.operationIdentifier
    let request = try session.requester.beginReadCertificate(
      operationId: identifier, signatureCertificate: true, localStartMs: Self.start,
      expiresAfterMs: Self.lifetime)
    _ = try deliver(request, to: session.custodian, at: Self.start)
    _ = try session.custodian.prerequisitesComplete(operationId: identifier, nowMs: Self.start)
    let ready = try session.custodian.advanceSigningRead(
      operationId: identifier, nowMs: Self.start, certificate: nil)
    #expect(ready.accepted && ready.action == .noAction)
    let late = Self.start + Self.lifetime + Self.tick
    let expired = try session.custodian.advanceSigningRead(
      operationId: identifier, nowMs: late, certificate: Data([1]))
    #expect(!expired.accepted)
    #expect(try session.custodian.expireDue(nowMs: late) == .noAction)
    let repeated = try session.custodian.advanceSigningRead(
      operationId: identifier, nowMs: late, certificate: Data([1]))
    #expect(!repeated.accepted && repeated.action == .noAction)
    #expect(
      try deliver(expired.action, to: session.requester, at: late)
        == .terminal(identifier, .operationExpired))
    #expect(
      (try? session.custodian.completeCertificate(operationId: identifier, der: Data([1]))) == nil)
  }
}
