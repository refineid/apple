// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @Suite
  internal struct HeldPin1Tests {
    private static let peer = Data("first peer".utf8)

    private static func scope(_ route: CardSessionRoute) throws -> HeldPin1.Scope {
      let card = try #require(RappCertificateFingerprint(certificate: Data("test card".utf8)))
      return HeldPin1.Scope(pairID: peer, card: card, route: route)
    }

    private static func accept(
      _ custody: HeldPin1, for scope: HeldPin1.Scope, epoch: UInt64
    ) throws {
      let entry = try #require(Pin1Entry(digits: "1234"))
      custody.settle(
        .accepted(entry, preVerifyProbe: .verified, card: scope.card),
        for: scope, startingEpoch: epoch)
    }

    @Test
    internal func aLockStopsQueuedWorkAndPreservesAnAlreadyStartedCommand() {
      let waiting = RappCardExecutor.Pin1ProbeObserver(deadline: .max)
      waiting.phoneLocked()
      #expect(!waiting.beginAuthentication())
      #expect(waiting.prevented == .lockedBeforeCredential)
      let sent = RappCardExecutor.Pin1ProbeObserver(deadline: .max)
      #expect(sent.beginAuthentication())
      sent.phoneLocked()
      #expect(sent.prevented == nil)
      #expect(sent.beginAuthentication())
    }

    @Test
    internal func preflightPromptNeedsTimeAndAContinuousWebLoginRoute() {
      let refusal = RappPhoneProxyDispatcher.preflightRetryRefusal
      #expect(refusal(.browserAuthenticate, true, 101, 100) == .expiredBeforeCredential)
      #expect(refusal(.webEidAuthenticate, false, 101, 100) == .expiredBeforeCredential)
      #expect(refusal(.webEidAuthenticate, false, 100, 100) == .cardUnavailable)
      #expect(refusal(.webEidAuthenticate, true, 100, 100) == nil)
      #expect(refusal(.browserAuthenticate, false, 99, 100) == nil)
    }

    @Test
    internal func onlyABlockedCredentialCanWaitForUnlock() throws {
      let observer = RappCardExecutor.Pin1ProbeObserver(deadline: .max)
      observer.phoneLocked()
      #expect(observer.prevented == nil)
      let entry = try #require(Pin1Entry(digits: "1234"))
      let ambiguous = RappCardExecutor.BrowserAuthenticationOutcome(
        outcome: .completionAmbiguous, preVerifyProbe: .verified,
        pristineAllowance: RetryCount.pristineAllowance, authenticatedCard: nil)
      guard
        case .clear = ambiguous.pin1Settlement(
          spending: .enteredPin1(entry), for: .webEidAuthenticate)
      else {
        Issue.record("A lock must not preserve custody after ambiguous completion")
        return
      }
      let expired = RappCardExecutor.Pin1ProbeObserver(deadline: 0)
      expired.phoneLocked()
      #expect(!expired.beginAuthentication())
      #expect(expired.prevented == .expiredBeforeCredential)
    }

    @Test
    internal func anEnteredPinNeedsThePairAndResumesOnlyOnTheOriginalField() {
      let custody = HeldPin1()
      let field = UUID()
      var login = HeldPin1.Login(
        pairID: Self.peer, route: .antenna(UUID()), epoch: custody.epoch, deadline: .max)
      #expect(custody.permits(login))
      custody.openedField(field)
      login.resuming = true
      #expect(custody.permits(login))
      custody.lostField(field)
      custody.openedField(UUID())
      #expect(!custody.permits(login))
      login.resuming = false
      #expect(custody.permits(login))
      custody.revoke(pairID: Self.peer)
      #expect(!custody.permits(login))
      #expect(!custody.accepts(pairID: Self.peer))
    }

    @Test
    internal func heldSignatureNeedsItsOriginalPresenceThroughSettlement() throws {
      let custody = HeldPin1()
      let scope = try Self.scope(.antenna(UUID()))
      let field = UUID()
      custody.openedField(field)
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      let lease = try #require(custody.lease(for: scope))
      #expect(custody.settle(.probed(.verified), for: scope, startingEpoch: lease.epoch))
      custody.lostField(field)
      custody.openedField(UUID())
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      #expect(!custody.settle(.probed(.verified), for: scope, startingEpoch: lease.epoch))
      custody.cancel(pairID: scope.pairID, startingEpoch: lease.epoch)
      #expect(custody.lease(for: scope) != nil)
    }

    @Test
    internal func cancellationAndRevocationArePairScoped() throws {
      let custody = HeldPin1()
      let scope = try Self.scope(.antenna(UUID()))
      let other = HeldPin1.Scope(
        pairID: Data("other".utf8), card: scope.card, route: scope.route)
      custody.openedField(UUID())
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      let lease = try #require(custody.lease(for: scope))
      custody.cancel(pairID: other.pairID, startingEpoch: lease.epoch)
      custody.revoke(pairID: other.pairID)
      try Self.accept(custody, for: other, epoch: lease.epoch)
      #expect(custody.entry(for: lease) != nil)
      #expect(custody.lease(for: other) == nil)
      custody.revoke(pairID: scope.pairID)
      #expect(custody.entry(for: lease) == nil)
    }

    @Test
    internal func registrationAloneCannotEstablishOrRestoreCustody() throws {
      let custody = HeldPin1()
      let scope = try Self.scope(.antenna(UUID()))
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      #expect(custody.lease(for: scope) == nil)
      let first = UUID()
      custody.openedField(first)
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      let issued = try #require(custody.lease(for: scope))
      let started = custody.epoch
      custody.lostField(first)
      #expect(custody.entry(for: issued) == nil)
      custody.openedField(UUID())
      try Self.accept(custody, for: scope, epoch: started)
      #expect(custody.lease(for: scope) == nil)
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      custody.lostField(first)
      #expect(custody.lease(for: scope) != nil)
      #expect(custody.entry(for: issued) == nil)
    }

    @Test
    internal func aDifferentPairCardOrRouteCannotUseOrInheritTheLease() throws {
      let custody = HeldPin1()
      custody.openedField(UUID())
      let scope = try Self.scope(.antenna(UUID()))
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      let lease = try #require(custody.lease(for: scope))
      let otherPair = HeldPin1.Scope(
        pairID: Data("other peer".utf8), card: scope.card, route: scope.route)
      let other = try #require(RappCertificateFingerprint(certificate: Data("other card".utf8)))
      #expect(custody.lease(for: otherPair) == nil)
      let nextRoute = try Self.scope(.antenna(UUID()))
      #expect(custody.lease(for: nextRoute) == nil)
      #expect(custody.lease(for: .init(pairID: Self.peer, card: other, route: scope.route)) == nil)
      #expect(!RappCardExecutor.SigningPin.heldPin1(lease).matches(other))
      try Self.accept(custody, for: otherPair, epoch: custody.epoch)
      #expect(custody.entry(for: lease) == nil)
      #expect(custody.lease(for: scope) == nil)
      #expect(custody.lease(for: otherPair) != nil)
    }

    @Test
    @MainActor
    internal func replacementInSameReaderNeedsAnotherEntry() throws {
      let custody = HeldPin1()
      let registry = DocumentRegistry()
      registry.replace([DocumentRegistryTests.antenna("Reader")])
      let scope = try Self.scope(.reader(try #require(registry.soleReader)))
      try Self.accept(custody, for: scope, epoch: custody.epoch)
      let issued = try #require(custody.lease(for: scope))
      let started = custody.epoch
      custody.keep(onlyFor: nil)
      registry.replace([])
      registry.replace([DocumentRegistryTests.antenna("Reader")])
      let next = try Self.scope(.reader(try #require(registry.soleReader)))
      #expect(next != scope)
      try Self.accept(custody, for: next, epoch: started)
      #expect(custody.entry(for: issued) == nil)
      #expect(custody.lease(for: next) == nil)
    }

    @Test
    internal func refusalAndUnreadableCountersInvalidateAlreadyApprovedWork() throws {
      let custody = HeldPin1()
      custody.openedField(UUID())
      let scope = try Self.scope(.antenna(UUID()))
      for probe in [RetryProbeOutcome.locked, .invalidated, .noInformation] {
        try Self.accept(custody, for: scope, epoch: custody.epoch)
        let lease = try #require(custody.lease(for: scope))
        let started = custody.epoch
        custody.retain(after: probe, pristineAllowance: RetryCount.pristineAllowance)
        try Self.accept(custody, for: scope, epoch: started)
        #expect(custody.entry(for: lease) == nil)
        #expect(custody.lease(for: scope) == nil)
      }
    }
  }
#endif
