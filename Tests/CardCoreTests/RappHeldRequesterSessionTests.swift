// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  @testable import CardCore
  import CryptoKit
  import Foundation
  import os
  import RappEngine
  import Testing

  /// The held session's answers before it is up and after it is down.
  @Suite("Held requester session")
  internal struct RappHeldRequesterSessionTests {
    private actor Reports {
      private(set) var received: [RappHeldRequesterSession.Report] = []

      func record(_ report: RappHeldRequesterSession.Report) {
        received.append(report)
      }
    }

    /// How many times the close report is looked for, and how long apart.
    private static let closeChecks = 50
    private static let closeCheckInterval = Duration.milliseconds(20)

    /// How long a second close is given to produce a report it must not.
    private static let repeatedCloseWait = Duration.milliseconds(50)

    private static func requester() throws -> RappPairRecord {
      let local = Curve25519.KeyAgreement.PrivateKey()
      let remote = Curve25519.KeyAgreement.PrivateKey()
      return try PairRecordFixture.makePairRecord(
        localStaticPrivate: local.rawRepresentation,
        localStaticPublic: local.publicKey.rawRepresentation,
        localRole: .requester,
        remotePublicKey: remote.publicKey.rawRepresentation)
    }

    @Test("Only an authenticated protocol violation suggests checking for updates")
    internal func interruptedOperation() async throws {
      let pair = try Self.requester()
      typealias Session = RappHeldRequesterSession
      let interruptions: [(RappConnectionCoordinator.CloseReason, Session.OperationError)] = [
        (.operation(.peerClosed(.protocolViolation)), .protocolViolation),
        (.operation(.protocolViolation), .protocolViolation),
        (.operation(.protocolFailure), .closed),
        (.transportFailure, .closed),
      ]
      for (reason, failure) in interruptions {
        let session = RappHeldRequesterSession(pair: pair) { report in
          guard case .closed(let reported) = report else {
            Issue.record("Expected a close report")
            return
          }
          #expect(reported == reason)
        }
        let (stream, pending) = AsyncThrowingStream<RappOperationResult, any Error>.makeStream()
        session.state.withLock { $0.pending = pending }
        session.finish(reason)
        await #expect(throws: failure) {
          var iterator = stream.makeAsyncIterator()
          _ = try await iterator.next()
        }
      }
    }

    @Test("A session-ending operation waits for the definitive revocation after the echo")
    internal func revocationPrecedesRelease() async throws {
      let pair = try Self.requester()
      let revoked = OSAllocatedUnfairLock(initialState: false)
      let session = RappHeldRequesterSession(pair: pair) { report in
        if case .closed(let reason) = report {
          revoked.withLock { $0 = reason.peerRevokedPairing }
        }
      }
      let coordinator = try RappConnectionCoordinator(
        role: .requester, pair: pair, displayName: RappLocalName.displayName,
        transport: session.transport,
        maximumLifetimeMilliseconds: RappRequesterPolicy.interactive
          .maximumOperationLifetimeMilliseconds)
      var identifier = UUID().uuid
      let operation = try #require(
        RappOperationIdentifier(withUnsafeBytes(of: &identifier) { Data($0) }))
      let (stream, pending) = AsyncThrowingStream<RappOperationResult, any Error>.makeStream()
      session.state.withLock { $0.pending = pending }
      await session.receive(.operationEnded(.dropped(operation)), from: coordinator)
      #expect(session.state.withLock { $0.pending != nil })
      #expect(!revoked.withLock { $0 })
      await session.receive(.closed(.operation(.pairRevoked)), from: coordinator)
      await #expect(throws: RappHeldRequesterSession.OperationError.closed) {
        var iterator = stream.makeAsyncIterator()
        _ = try await iterator.next()
      }
      #expect(revoked.withLock { $0 })
    }

    @Test("A queued TLS request loses its turn when a local card takes precedence")
    internal func supersededRequestDoesNotDispatch() async throws {
      let session = RappHeldRequesterSession(pair: try Self.requester()) { _ in
        // No live peer.
      }
      defer { session.close() }
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("leaf".utf8)))
      let binding = try #require(
        RappHeldRequesterSession.CardBinding.observing(.present(leaf), after: nil))
      session.state.withLock { held in
        held.established = true
        held.cardBinding = binding
        held.operating = true
      }
      let operation = RappRequesterOperation.browserAuthentication(
        displayContext: "browser", keyProfile: .ecdsaP256,
        algorithm: .ecdsaSHA256, digest: Data("digest".utf8))
      let selected = OSAllocatedUnfairLock(initialState: true)
      let request = Task {
        try await session.performBound(operation, for: binding, until: .distantFuture) {
          // A check before queuing would still allow this request.
          selected.withLock { $0 }
        }
      }
      for _ in 0..<Self.closeChecks {
        if session.state.withLock({ !$0.waitingForTurn.isEmpty }) { break }
        try await Task.sleep(for: Self.closeCheckInterval)
      }
      #expect(session.state.withLock { !$0.waitingForTurn.isEmpty })
      selected.withLock { $0 = false }
      session.releaseTurn()
      await #expect(throws: RappHeldRequesterSession.OperationError.closed) {
        try await request.value
      }
      #expect(!session.state.withLock { $0.operating })
    }

    @Test
    internal func signingWithdrawalLeavesAuthenticationAndExpiresEarlierSigning() throws {
      let certificate = Data("synthetic authentication certificate".utf8)
      let card = RappCardPresence.present(
        try #require(RappCertificateFingerprint(certificate: certificate)))
      var state = RappHeldRequesterSession.State()
      let available = RappCardStatus(card: card, reader: .attached, signing: .available)
      state.observe(available)
      let signing = try #require(state.signingBinding)
      let authentication = try #require(state.cardBinding)
      state.observe(RappCardStatus(card: card, reader: .attached, signing: .pin2ChangeRequired))
      #expect(state.binding(for: .readSignatureCertificate) == nil)
      #expect(state.binding(for: .readAuthenticationCertificate) == authentication)
      state.observe(available)
      #expect(state.signingBinding != nil)
      #expect(state.signingBinding != signing)
      #expect(state.cardBinding == authentication)
    }

    @Test
    internal func deferredDiscoveryExpiresWhenTheOfferChanges() throws {
      let certificate = Data("synthetic authentication certificate".utf8)
      let card = RappCardPresence.present(
        try #require(RappCertificateFingerprint(certificate: certificate)))
      var state = RappHeldRequesterSession.State()
      let deferred = RappCardStatus(card: card, reader: .absent, signing: .onDemand)
      state.observe(deferred)
      let signing = try #require(state.signingBinding)
      let authentication = try #require(state.cardBinding)
      state.observe(deferred)
      #expect(state.signingBinding == signing)
      state.observe(RappCardStatus(card: card, reader: .absent, signing: .available))
      #expect(state.signingBinding != signing)
      state.observe(deferred)
      #expect(state.signingBinding != signing)
      state.observe(RappCardStatus(card: card, reader: .absent, signing: .unavailable))
      #expect(state.signingBinding == nil)
      #expect(state.cardBinding == authentication)
    }

    @Test("Cancellation during selection closes the session without arming a response")
    internal func cancelledSelectionCannotDispatch() async throws {
      let session = RappHeldRequesterSession(pair: try Self.requester()) { _ in
        // No live peer.
      }
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("leaf".utf8)))
      let binding = try #require(
        RappHeldRequesterSession.CardBinding.observing(.present(leaf), after: nil))
      session.state.withLock { held in
        held.established = true
        held.signingBinding = binding
      }
      let request = Task {
        try await session.performBound(
          .readSignatureCertificate, for: binding, until: .distantFuture
        ) {
          withUnsafeCurrentTask { $0?.cancel() }
          return true
        }
      }
      await #expect(throws: RappHeldRequesterSession.OperationError.closed) {
        try await request.value
      }
      #expect(session.state.withLock { $0.finished && $0.pending == nil && !$0.operating })
    }

    @Test("Cancelled and expired waiters leave the active operation alone")
    internal func abandonedWaitersCannotTakeTheTurn() async throws {
      let session = RappHeldRequesterSession(pair: try Self.requester()) { _ in
        // No live peer.
      }
      defer { session.close() }
      try await session.takeTurn(until: .distantFuture)
      defer { session.releaseTurn() }
      let request = Task { try await session.takeTurn(until: .distantFuture) }
      for _ in 0..<Self.closeChecks {
        if session.state.withLock({ !$0.waitingForTurn.isEmpty }) { break }
        try await Task.sleep(for: Self.closeCheckInterval)
      }
      #expect(session.state.withLock { !$0.waitingForTurn.isEmpty })
      request.cancel()
      await #expect(throws: CancellationError.self) {
        try await request.value
      }
      let shortWait: TimeInterval = 0.05
      await #expect(throws: RappHeldRequesterSession.OperationError.terminal(.operationExpired)) {
        try await session.takeTurn(until: Date().addingTimeInterval(shortWait))
      }
      #expect(session.state.withLock { $0.waitingForTurn.isEmpty && $0.operating && !$0.finished })
    }

    @Test("A read before the session is up is refused, and after it ended too")
    internal func readsOutsideTheSessionAreRefused() async throws {
      let reports = Reports()
      let session = RappHeldRequesterSession(pair: try Self.requester()) { report in
        Task { await reports.record(report) }
      }
      await #expect(throws: RappHeldRequesterSession.OperationError.notEstablished) {
        try await session.readAuthenticationCertificate()
      }
      session.close()
      var closed = false
      for _ in 0..<Self.closeChecks where !closed {
        closed = await reports.received.contains(.closed(.localRequest))
        if !closed { try await Task.sleep(for: Self.closeCheckInterval) }
      }
      #expect(closed)
      await #expect(throws: RappHeldRequesterSession.OperationError.closed) {
        try await session.readAuthenticationCertificate()
      }
      // A second end is not reported.
      session.close()
      try await Task.sleep(for: Self.repeatedCloseWait)
      #expect(await reports.received == [.closed(.localRequest)])
    }
  }
#endif
