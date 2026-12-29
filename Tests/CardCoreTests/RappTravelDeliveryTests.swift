// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  @testable import CardCore
  import CryptoKit
  import Foundation
  import RappEngine
  import Testing

  @Suite
  @MainActor
  internal struct RappTravelDeliveryTests {
    internal enum Outcome: CaseIterable, Sendable {
      case delivered
      case expired
      case stalled
      case transportFailure
      case withdrawnDuringWrite
    }

    @MainActor
    private final class Delivery {
      var atLastSend: Outcome?
      var approved = true
      var delivered = false

      func write() async throws {
        guard let atLastSend else { return }
        #expect(!delivered)
        self.atLastSend = nil
        if atLastSend == .stalled {
          try await Task.sleep(for: .seconds(4))
          Issue.record("A stalled send outlived its operation")
        }
        if atLastSend == .transportFailure { throw CancellationError() }
        if atLastSend == .withdrawnDuringWrite { approved = false }
      }
    }

    private static func pair(
      _ local: Curve25519.KeyAgreement.PrivateKey,
      _ peer: Curve25519.KeyAgreement.PrivateKey,
      role: RappEndpointRole
    ) throws -> RappPairRecord {
      try PairRecordFixture.makePairRecord(
        localStaticPrivate: local.rawRepresentation,
        localStaticPublic: local.publicKey.rawRepresentation,
        localRole: role, remotePublicKey: peer.publicKey.rawRepresentation)
    }

    private static func response(_ request: RappTravelRequest) throws -> RappTravelResult {
      let fields: [RappTravelDetail: String] = [
        .surname: "EXAMPLE", .givenNames: "ANNA", .dateOfBirth: "1974-08-12", .sex: "F",
        .nationality: "UTO", .issuingCountry: "UTO", .documentType: "TD3",
        .documentNumber: "L898902C3", .dateOfExpiry: "2012-04-15",
      ]
      return try #require(
        RappTravelResult(
          request: request, portrait: nil, signature: nil,
          signatureAvailability: .unavailable, details: fields))
    }

    private static func approved(_ proxy: RappConnectionCoordinator) async throws
      -> RappOperationIdentifier
    {
      for await event in proxy.events {
        switch event {
        case .established:
          try await proxy.reportCardStatus(
            .init(card: .absent, reader: .absent, signing: .unavailable, travel: true))
        case .inspectPrerequisites(let operation, _):
          try await proxy.prerequisitesComplete(operationID: operation)
        case .awaitUserApproval(let operation, _):
          try await proxy.reportProgress(operationID: operation, event: .consentShown)
          try await proxy.approve(operationID: operation)
        case .executeCardCommand(let operation, _):
          let count = try #require(RappTravelProgress(accepted: 1, total: 1))
          try await proxy.reportTravel(count, operationID: operation)
          return operation
        case .peerNamed:
          break
        default:
          throw RappIntegrationFixtures.TestFailure.unexpectedConnectionEvent
        }
      }
      throw RappIntegrationFixtures.TestFailure.operationEndedWithoutResult
    }

    private static func checkTransfer(
      _ proxy: RappConnectionCoordinator,
      request: RappTravelRequest,
      state: Delivery,
      outcome: Outcome
    ) async throws {
      let operation = try await Self.approved(proxy)
      if outcome == .expired { try await Task.sleep(for: .milliseconds(350)) }
      state.atLastSend = outcome
      do {
        try await proxy.completeTravel(
          Self.response(request), operationID: operation,
          onDelivery: { state.delivered = true }, isCurrent: { state.approved })
        #expect(outcome == .delivered)
      } catch is CancellationError {
        #expect(outcome != .delivered)
      }
      #expect(state.delivered == (outcome == .delivered))
      #expect(state.atLastSend == nil)
    }

    @Test(arguments: Outcome.allCases)
    internal func onlySuccessfulFinalSendCanCreatePermission(_ outcome: Outcome) async throws {
      let state = Delivery()
      let server = Curve25519.KeyAgreement.PrivateKey()
      let client = Curve25519.KeyAgreement.PrivateKey()
      let (requests, send) = AsyncStream<Data>.makeStream()
      let (replies, reply) = AsyncStream<Data>.makeStream()
      let proxy = try RappConnectionCoordinator(
        role: .proxy, pair: Self.pair(server, client, role: .proxy),
        displayName: TestDisplayNames.custodian,
        transport: RappClosureFrameTransport(
          sender: { frame in
            try await state.write()
            reply.yield(frame)
          }, closer: { reply.finish() }),
        maximumLifetimeMilliseconds: outcome == .expired || outcome == .stalled ? 300 : 60_000)
      let requester = try RappConnectionCoordinator(
        role: .requester, pair: Self.pair(client, server, role: .requester),
        displayName: TestDisplayNames.requester,
        transport: RappClosureFrameTransport(
          sender: { send.yield($0) }, closer: { send.finish() }),
        maximumLifetimeMilliseconds: 60_000)
      let incoming = Task { for await frame in requests { await proxy.receive(frame) } }
      let outgoing = Task { for await frame in replies { await requester.receive(frame) } }
      let timeout = Task {
        try await Task.sleep(for: .seconds(5))
        await proxy.transportClosed()
      }
      defer {
        incoming.cancel()
        outgoing.cancel()
        timeout.cancel()
      }
      let request = try #require(RappTravelRequest(fields: .details))
      let begin = Task {
        for await event in requester.events {
          if case .cardStatus = event {
            try await requester.beginTravel(request)
            return
          }
        }
      }
      defer { begin.cancel() }
      await proxy.start()
      await requester.start()
      try await Self.checkTransfer(proxy, request: request, state: state, outcome: outcome)
      await proxy.transportClosed()
      await requester.transportClosed()
    }
  }
#endif
