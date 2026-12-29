// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore
@testable import RappEngine

@Suite("RAPP SCS requests across an established session")
internal struct ScsDriveTests {
  private static let start = OperationFixture.startMilliseconds
  private static let lifetime = OperationFixture.lifetimeMilliseconds
  private static let approvedAt = OperationFixture.approvalMilliseconds
  private static let requestID = OperationFixture.operationIdentifier

  private static func session(_ grants: [ProfileName] = everyProfile) throws -> LiveSession {
    try establishedSession(try PairedBridges.pair(granting: grants), nowMilliseconds: start)
  }

  private static func fixture() throws -> ScsFixture {
    try ScsFixture(OperationBodyTests.corpus().fixedInputs)
  }

  /// The app validates the service and selection before reporting prerequisites.
  ///
  /// This drive exercises the transport and consent boundary with synthetic evidence.
  private static func approve(
    _ value: RappScsRequest, as identifier: RappOperationIdentifier, on session: LiveSession
  ) throws {
    let request = try session.requester.beginScsSign(
      operationId: identifier, request: value, localStartMs: start, expiresAfterMs: lifetime)
    guard
      case .custodianStep(identifier, .inspectPrerequisites, let descriptor) =
        try deliver(request, to: session.custodian, at: start)
    else { throw DriveFailure(description: "SCS requires prerequisite checks") }
    let operation = RappOperationDriver.Operation(descriptor)
    #expect(operation.kind == .scsSign)
    #expect(!operation.kind.isSafeRead)
    #expect(operation.scs == value.binding)
    #expect(operation.certificate == value.binding.authenticationFingerprint)
    #expect(operation.displayContext == value.binding.origin)
    #expect(operation.algorithm?.binding == value.algorithm)
    #expect(operation.keyProfile?.binding == value.keyProfile)
    #expect(operation.digest == value.digest)
    let custodian = session.custodian
    #expect(try custodian.scsDeadline(operationId: identifier) > start)
    #expect(
      try custodian.prerequisitesComplete(operationId: identifier, nowMs: start)
        == .custodianStep(identifier, .awaitUserApproval, descriptor))
    #expect(throws: RappBindingError.WrongPhase) {
      try custodian.approve(operationId: identifier, approvedAtMs: approvedAt)
    }
    let shown = try custodian.reportProgress(operationId: identifier, event: .consentShown)
    #expect(
      try deliver(shown, to: session.requester, at: start) == .progress(identifier, .consentShown))
    #expect(
      try custodian.approve(operationId: identifier, approvedAtMs: approvedAt)
        == .custodianStep(identifier, .executeCardCommand, descriptor))
    #expect(throws: RappBindingError.WrongPhase) {
      try custodian.approve(operationId: identifier, approvedAtMs: approvedAt)
    }
  }

  @Test("Begin and execute preserve the binding and each need a fresh approval")
  internal func agreement() throws {
    let session = try Self.session()
    let fixture = try Self.fixture()
    let requests = try fixture.requests()
    let begin = try #require(requests["begin-authentication"])
    let execute = try #require(requests["execute-challenge"])
    #expect(execute.binding.form.agreement == fixture.agreement)
    for (identifier, request) in [(fixture.agreement, begin), (Self.requestID, execute)] {
      try Self.approve(request, as: identifier, on: session)
      #expect(throws: RappBindingError.WrongPhase) {
        try session.custodian.completeSignature(
          operationId: identifier, signature: OperationFixture.signature.dropLast())
      }
      let answer = try session.custodian.completeSignature(
        operationId: identifier, signature: OperationFixture.signature)
      #expect(
        try deliver(answer, to: session.requester, at: Self.approvedAt)
          == .completed(identifier, .signature(OperationFixture.signature)))
      #expect(throws: RappBindingError.WrongPhase) {
        try session.custodian.scsAgreementDeadline(operationId: identifier)
      }
    }
  }

  @Test("The other grant never permits an SCS signature", arguments: ["document", "challenge"])
  internal func grant(name: String) throws {
    let inputs = try OperationBodyTests.corpus().fixedInputs
    let requests = try ScsFixture(inputs).requests()
    let request = try #require(requests[name])
    let session = try Self.session(name == "document" ? [.authentication] : [.documentSigning])
    #expect(throws: RappBindingError.InvalidInput) {
      try session.requester.beginScsSign(
        operationId: Self.requestID, request: request, localStartMs: Self.start,
        expiresAfterMs: Self.lifetime)
    }
    let body = try OperationBodyTests.request(inputs, .scsSign(request)).wireBody()
    let foreign = try injected(.operationRequest, body, from: session.requester)
    let refusal = session.custodian.receiveFrame(bytes: foreign, nowMs: Self.start)
    let result = try opened(try frame(refusal), by: session.requester)
    #expect(result.body["error"] == .text(ResultError.unauthorized.rawValue))
    #expect(result.body["status"] == .text(ResultStatus.rejected.rawValue))
  }

  @Test("Begin approval cannot renew the agreement while the phone waits to unlock")
  internal func agreementExpiry() throws {
    let session = try Self.session()
    let requests = try Self.fixture().requests()
    let begin = try #require(requests["begin-signature"])
    let identifier = Self.requestID
    try Self.approve(begin, as: identifier, on: session)
    let deadline = Self.start + OperationRequest.scsAgreementLifetimeMilliseconds
    #expect(try session.custodian.scsAgreementDeadline(operationId: identifier) == deadline)
    #expect(try session.custodian.scsDeadline(operationId: identifier) == deadline)
    #expect(throws: RappBindingError.WrongPhase) {
      try session.custodian.expireUnstartedScs(operationId: identifier, nowMs: deadline)
    }
    let expiry = try session.custodian.expireUnstartedScs(
      operationId: identifier, nowMs: deadline + 1)
    let result = try opened(try frame(expiry), by: session.requester)
    #expect(result.body["error"] == .text(ResultError.operationExpired.rawValue))
    #expect(result.body["status"] == .text(ResultStatus.cancelled.rawValue))
  }

  @Test("Signature widths match the selected card profile for every SCS form")
  internal func signatureWidths() throws {
    for value in try Self.fixture().requests().values {
      let profile = RappOperationDriver.KeyProfile(value.keyProfile).cardKeyProfile
      let length = profile.rawSignatureLength
      let operation = CardOperation.scsSign(value)
      let signature = Data(repeating: OperationFill.signature, count: length)
      #expect(CardOperationResult.signature(signature).answers(operation))
      #expect(!CardOperationResult.signature(signature.dropLast()).answers(operation))
      #expect(!CardOperationResult.signature(signature + signature).answers(operation))
      #expect(!CardOperationResult.signatures([signature]).answers(operation))
    }
  }

  @Test("A delayed signature cannot start an expired agreement")
  internal func lateSignature() throws {
    let session = try Self.session()
    let requests = try Self.fixture().requests()
    let begin = try #require(requests["begin-authentication"])
    try Self.approve(begin, as: Self.requestID, on: session)
    let answer = try session.custodian.completeSignature(
      operationId: Self.requestID, signature: OperationFixture.signature)
    let late = Self.start + OperationRequest.scsAgreementLifetimeMilliseconds + 1
    #expect(
      try deliver(answer, to: session.requester, at: late)
        == .sessionClosed(reason: nil, endedOperation: .dropped(Self.requestID)))
  }
}
