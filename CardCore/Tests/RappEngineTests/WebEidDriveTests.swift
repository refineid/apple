// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import RappEngine

internal struct WebEidDriveTests {
  private static let start = OperationFixture.startMilliseconds
  private static let lifetime = OperationFixture.lifetimeMilliseconds

  @Test("Web eID binds the origin and reaches the card only through approval")
  internal func freshAuthentication() throws {
    let session = try establishedSession(
      try PairedBridges.pair(granting: everyProfile), nowMilliseconds: Self.start)
    let identifier = OperationFixture.operationIdentifier
    let leaf = try #require(RappCertificateFingerprint(certificate: Data("synthetic".utf8)))
    let nonceHash = OperationFixture.digest
    let originHash = Data(SHA256.hash(data: Data(OperationFixture.origin.utf8)))
    let digest = Data(SHA256.hash(data: originHash + nonceHash))
    let request = try session.requester.beginWebEidAuthentication(
      operationId: identifier,
      request: RappWebEidRequest(
        binding: RappWebEidBinding(
          origin: OperationFixture.origin, certificate: leaf, nonceHash: nonceHash),
        keyProfile: .ecdsaP256,
        algorithm: .ecdsaSha256, digest: digest),
      localStartMs: Self.start,
      expiresAfterMs: Self.lifetime)
    guard
      case .custodianStep(identifier, .inspectPrerequisites, let descriptor) =
        try deliver(request, to: session.custodian, at: Self.start)
    else { throw DriveFailure(description: "expected a prerequisite check") }
    #expect(descriptor.kind == .webEidAuthenticate)
    #expect(descriptor.displayContext == OperationFixture.origin)
    guard
      case .custodianStep(identifier, .awaitUserApproval, let prompt) =
        try session.custodian.prerequisitesComplete(operationId: identifier, nowMs: Self.start)
    else { throw DriveFailure(description: "expected a fresh PIN prompt") }
    #expect(prompt.kind == .webEidAuthenticate)
    guard
      case .custodianStep(identifier, .executeCardCommand, let command) =
        try session.custodian.approve(
          operationId: identifier, approvedAtMs: OperationFixture.approvalMilliseconds)
    else { throw DriveFailure(description: "expected a single approved command") }
    #expect(command.kind == .webEidAuthenticate)
    #expect(command.digest == digest)
    #expect(command.certificate == leaf)
    let answer = try session.custodian.completeSignature(
      operationId: identifier, signature: OperationFixture.signature)
    #expect(
      try deliver(answer, to: session.requester, at: Self.start)
        == .completed(identifier, .signature(OperationFixture.signature)))
  }
}
