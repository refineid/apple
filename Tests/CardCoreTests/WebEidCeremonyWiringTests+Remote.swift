// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security
import Testing

@testable import CardCore

extension WebEidCeremonyWiringTests {
  @Test("Cancellation after a phone claim prevents a success receipt")
  internal func cancelledPhoneCannotAnswer() throws {
    let dir = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = WebEidFreshPinLeaseStore(directory: dir)
    let fixture = try Self.makeFixture(cancelHash: nil, remote: true)
    let request = fixture.request
    let lease = WebEidFreshPinLease(
      leaseID: UUID(), signingDigest: fixture.expectedDigest,
      expiresAt: Date().addingTimeInterval(TimeInterval(Self.deadlineSeconds)))
    #expect(store.writeLease(lease) == .written)
    #expect(store.stageRemoteLogin(request, lease: lease))
    let login = try #require(
      store.claimRemoteLogin(
        lease: lease, digest: fixture.expectedDigest,
        certificate: request.certificateDER, profile: request.profile))
    #expect(store.revokeLease(leaseID: lease.leaseID) == .revoked)
    let receipt = WebEidFreshPinReceipt(
      leaseID: lease.leaseID, signingDigest: fixture.expectedDigest,
      signature: Data("test".utf8), certificateSHA256: login.certificateSHA256)
    #expect(!store.writeReceipt(receipt))
    #expect(store.takeReceipt(leaseID: lease.leaseID) == nil)
  }

  @Test("A phone login carries one site and can never fall back to another prompt")
  internal func pairedLoginIsClaimedOnce() throws {
    let dir = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = WebEidFreshPinLeaseStore(directory: dir)
    let fixture = try Self.makeFixture(cancelHash: nil, remote: true)
    let deps = WebEidNativeCeremonyRunner.Dependencies(
      leaseStore: store, gate: Self.makeGate(start: ContinuousClock.now))
    let result = WebEidNativeCeremonyRunner.run(request: fixture.request, dependencies: deps) {
      lease, _, _ in
      let reader = WebEidFreshPinLeaseStore(directory: dir)
      func claim() -> WebEidFreshPinLeaseStore.RemoteLogin? {
        reader.claimRemoteLogin(
          lease: lease, digest: fixture.expectedDigest,
          certificate: fixture.request.certificateDER, profile: fixture.request.profile)
      }
      let login = claim()
      #expect(login?.origin == fixture.request.origin)
      #expect(login?.nonceHash == Data(SHA256.hash(data: Data(Self.challengeNonce.utf8))))
      #expect(claim() == nil)
      return .failure(NSError(domain: NSOSStatusErrorDomain, code: Int(errSecItemNotFound)))
    }
    guard case .error = result else {
      Issue.record("The iPad must not retry a paired operation through the app")
      return
    }
    #expect(store.inspectLeases(matchingDigest: fixture.expectedDigest).matchedTerminatedLease)
  }

  @Test(
    "Phone logins reject cancellation, other certificates, challenges and sites",
    arguments: ["cancel", "certificate", "digest", "origin"])
  internal func rejectsChangedLogin(_ change: String) throws {
    let dir = try Self.makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = WebEidFreshPinLeaseStore(directory: dir)
    let fixture = try Self.makeFixture(cancelHash: nil, remote: true)
    let request = fixture.request
    let lease = WebEidFreshPinLease(
      leaseID: UUID(), signingDigest: fixture.expectedDigest,
      expiresAt: Date().addingTimeInterval(TimeInterval(Self.deadlineSeconds)))
    #expect(store.writeLease(lease) == .written)
    let otherSite = try #require(WebEidOrigin("https://other.test"))
    let staged = WebEidNativeCeremonyRunner.Request(
      origin: change == "origin" ? otherSite : request.origin,
      challengeNonce: request.challengeNonce,
      certificateDER: request.certificateDER, profile: request.profile,
      appVersion: Self.appVersion, remote: true)
    #expect(store.stageRemoteLogin(staged, lease: lease))
    if change == "cancel" { #expect(store.revokeLease(leaseID: lease.leaseID) == .revoked) }
    let digest =
      change == "digest" ? Data(fixture.expectedDigest.reversed()) : fixture.expectedDigest
    let certificate = change == "certificate" ? Data() : request.certificateDER
    #expect(
      store.claimRemoteLogin(
        lease: lease, digest: digest, certificate: certificate,
        profile: request.profile) == nil)
  }
}
