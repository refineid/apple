// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

extension BridgeDriveTests {
  @Test
  internal func aLockAfterApprovalDoesNotRenewTheLoginDeadline() throws {
    let session = try establishedSession(
      try PairedBridges.pair(granting: everyProfile), nowMilliseconds: Self.start)
    let identifier = OperationFixture.operationIdentifier
    try Self.authenticationAwaitingConsent(session, identifier)
    _ = try session.custodian.approve(
      operationId: identifier, approvedAtMs: OperationFixture.approvalMilliseconds)
    let deadline = try session.custodian.loginDeadline(operationId: identifier)
    #expect(deadline == Self.start + Self.lifetime)
    #expect(throws: RappBindingError.WrongPhase) {
      try session.custodian.expireUnstartedLogin(operationId: identifier, nowMs: deadline)
    }
    let late = deadline + Self.tick
    let expired = try session.custodian.expireUnstartedLogin(operationId: identifier, nowMs: late)
    #expect(
      try deliver(expired, to: session.requester, at: late)
        == .terminal(identifier, .operationExpired))
    #expect(throws: RappBindingError.WrongPhase) {
      try session.custodian.loginDeadline(operationId: identifier)
    }
  }

}
