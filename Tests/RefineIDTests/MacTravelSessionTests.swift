// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  @testable import CardCore
  import CryptoKit
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @Suite
  @MainActor
  internal struct MacTravelSessionTests {
    internal enum Outcome: CaseIterable, Sendable {
      case approved
      case cached
      case corrupt
      case declined
      case disconnected
      case missing
      case replaced
      case reset
      case revoked
    }

    private final class FakeReader: MacTravelProvider {
      let queue = CustodianCardQueue<UUID>()
      let disclosure = TravelDisclosure()
      var revoked: Data?
      var available = true
      var attachment: ReaderAttachment? = ReaderAttachment(DocumentRegistryTests.antenna("Mac"))
      var outcome = Outcome.disconnected
      var attempts = 0

      func read(
        _ request: RappTravelRequest, via transfer: TravelTransfer, access _: CardAccessNumber
      ) async throws -> RappTravelResult {
        attempts += 1
        switch outcome {
        case .approved, .cached:
          break
        case .corrupt:
          throw TravelDocumentReader.ReadError.readFailed
        case .missing:
          throw TravelDocumentReader.ReadError.noCardPresent
        case .replaced:
          available = false
        case .reset:
          attachment?.retire()
          attachment = ReaderAttachment(DocumentRegistryTests.antenna("Mac"))
        case .declined, .disconnected, .revoked:
          Issue.record("An unapproved request reached the card.")
          throw CancellationError()
        }
        let count = try #require(RappTravelProgress(accepted: 240, total: 240))
        try await transfer.coordinator.reportTravel(count, operationID: transfer.operation)
        return try #require(
          RappTravelResult(
            request: request, portrait: nil, signature: nil,
            details: [.documentNumber: "SPECIMEN"]))
      }

      func peerNamed(_ name: RappDisplayName) { #expect(name.text == "Requester") }

      func revoke(_ pairID: Data) {
        revoked = pairID
        available = false
      }
    }

    private struct Peers {
      let pairID: Data
      let server: RappConnectionCoordinator
      let client: RappConnectionCoordinator
      let sending: AsyncStream<Data>
      let replies: AsyncStream<Data>

      init() throws {
        let local = Curve25519.KeyAgreement.PrivateKey()
        let remote = Curve25519.KeyAgreement.PrivateKey()
        let (requests, input) = AsyncStream<Data>.makeStream()
        let (responses, output) = AsyncStream<Data>.makeStream()
        sending = requests
        replies = responses
        let serverPair = try PairRecordFixture.makePairRecord(
          localStaticPrivate: local.rawRepresentation,
          localStaticPublic: local.publicKey.rawRepresentation,
          localRole: .proxy, remotePublicKey: remote.publicKey.rawRepresentation)
        let clientPair = try PairRecordFixture.makePairRecord(
          localStaticPrivate: remote.rawRepresentation,
          localStaticPublic: remote.publicKey.rawRepresentation,
          localRole: .requester, remotePublicKey: local.publicKey.rawRepresentation)
        pairID = serverPair.metadata().pairId
        server = try RappConnectionCoordinator(
          role: .proxy, pair: serverPair, displayName: #require(RappDisplayName("Reader")),
          transport: RappClosureFrameTransport(
            sender: { output.yield($0) }, closer: { output.finish() }),
          maximumLifetimeMilliseconds: RappRequesterPolicy.interactive
            .maximumOperationLifetimeMilliseconds)
        client = try RappConnectionCoordinator(
          role: .requester, pair: clientPair, displayName: #require(RappDisplayName("Requester")),
          transport: RappClosureFrameTransport(
            sender: { input.yield($0) }, closer: { input.finish() }),
          maximumLifetimeMilliseconds: RappRequesterPolicy.interactive
            .maximumOperationLifetimeMilliseconds)
      }
    }

    @Test
    internal func sharingRequiresTheSamePassportInsertion() throws {
      let registry = DocumentRegistry()
      let observed = ReaderSlotObservation(
        name: "Reader", state: .validCard, answerToReset: CardAnswers.passport)
      func selected() -> MacTravelServer.Passport? {
        MacTravelServer.Passport.selected(observed.name, in: registry)
      }
      registry.replace([LocalInsertion(observation: observed)])
      let initial = try #require(selected())
      registry.replace([DocumentRegistryTests.antenna(observed.name)])
      #expect(selected() == nil)
      registry.replace([LocalInsertion(observation: observed)])
      #expect(selected() != initial)
      registry.replace([])
      #expect(selected() == nil)
    }

    @Test
    internal func separatePassportVaultNeverEnablesAnOrdinaryMacOffer() {
      let reader = MacTravelServer()
      #expect(!RappPairingModel().offersPassport)
      #expect(reader.pairing.offersPassport)
      #expect(reader.pairing.phase == .idle)
      #expect(reader.device == nil)
      #expect(!reader.available)
      reader.stop()
      #expect(reader.source == nil)
    }

    @Test
    internal func standaloneTravelOnly() throws {
      let fields = try #require(RappTravelRequest(fields: .all))
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("sample".utf8)))
      let named = try #require(RappTravelRequest(fields: .images, certificate: leaf))
      #expect(MacTravelSession.supports(kind: .readTravel, request: fields))
      #expect(!MacTravelSession.supports(kind: .readTravel, request: named))
      #expect(!MacTravelSession.supports(kind: .readTravel, request: nil))
      let others: [RappOperationDriver.OperationKind] = [
        .inspectCard, .readIdentity, .readAuthenticationCertificate, .readSignatureCertificate,
        .browserAuthenticate, .webEidAuthenticate, .signDocument, .batchSignDocuments,
      ]
      for kind in others {
        #expect(!MacTravelSession.supports(kind: kind, request: fields))
      }
    }

    @Test(arguments: Outcome.allCases)
    internal func linkedRequestIsBoundToOneGrantAndOneCard(_ outcome: Outcome) async throws {
      let peers = try Peers()
      let reader = FakeReader()
      reader.outcome = outcome
      if outcome == .cached {
        let number = try #require(
          CardAccessNumber(digits: String(repeating: "1", count: CardAccessNumber.digitCount)))
        reader.attachment?.remember(number)
      }
      let session = MacTravelSession(
        pairID: peers.pairID, device: "Requester", server: reader, coordinator: peers.server)
      let events = Task { await session.run() }
      let incoming = Task { for await frame in peers.sending { await peers.server.receive(frame) } }
      let outgoing = Task { for await frame in peers.replies { await peers.client.receive(frame) } }
      let timeout = Task {
        try await Task.sleep(for: .seconds(5))
        await peers.client.transportClosed()
        await peers.server.transportClosed()
      }
      defer {
        session.stop()
        timeout.cancel()
        incoming.cancel()
        outgoing.cancel()
        events.cancel()
      }
      await peers.server.start()
      await peers.client.start()
      try await requestNumber(peers)
      try await respond(to: peers, reader: reader, session: session, outcome: outcome)
      await events.value
      #expect(reader.revoked == (outcome == .revoked ? peers.pairID : nil))
      await peers.client.transportClosed()
      #expect(reader.disclosure.prompt == nil)
    }

    private func respond(
      to peers: Peers, reader: FakeReader, session: MacTravelSession, outcome: Outcome
    ) async throws {
      if outcome == .cached {
        await verify(outcome, client: peers.client)
        #expect(reader.attempts == 1)
        #expect(reader.disclosure.prompt == nil)
        await peers.server.transportClosed()
        return
      }
      let prompt = try await waitForPrompt(reader)
      #expect(reader.attempts == 0)
      switch outcome {
      case .revoked:
        session.stop()
        await peers.client.closePairingRevoked()
      case .disconnected:
        await peers.server.transportClosed()
      default:
        let number = CardAccessNumber(
          digits: String(repeating: "0", count: CardAccessNumber.digitCount))
        reader.disclosure.resolve(prompt.identifier, allow: outcome != .declined, entered: number)
        await verify(outcome, client: peers.client)
        await peers.server.transportClosed()
      }
    }

    private func requestNumber(_ peers: Peers) async throws {
      let request = try #require(
        RappTravelRequest(fields: RappTravelDetail.documentNumber.selection))
      var sent = false
      for await event in peers.client.events {
        if case .cardStatus(let status) = event {
          #expect(
            status.travel && !status.cardTravel && status.card == .absent
              && status.signing == .unavailable)
          try await peers.client.beginTravel(request)
          sent = true
          break
        }
      }
      try #require(sent)
    }

    private func waitForPrompt(_ reader: FakeReader) async throws -> TravelDisclosure.Prompt {
      for _ in 0..<200 where reader.disclosure.prompt == nil {
        try await Task.sleep(for: .milliseconds(5))
      }
      let prompt = try #require(reader.disclosure.prompt)
      #expect(prompt.fields == RappTravelDetail.documentNumber.selection && !prompt.hasAccess)
      #expect(prompt.device == "Requester")
      #expect(!reader.disclosure.ready)
      await reader.disclosure.appeared(prompt)
      #expect(reader.disclosure.ready)
      return prompt
    }

    private func verify(_ outcome: Outcome, client: RappConnectionCoordinator) async {
      for await event in client.events {
        switch event {
        case .completed(_, .travel(let result)):
          #expect(
            (outcome == .approved || outcome == .cached)
              && result.details[.documentNumber] == "SPECIMEN")
          #expect(result.portrait == nil && result.signature == nil && result.details.count == 1)
          return
        case .terminal(_, let reason):
          switch outcome {
          case .corrupt, .replaced, .reset:
            #expect(reason == .operationFailed)
          case .declined:
            #expect(reason == .userCancelled)
          case .missing:
            #expect(reason == .cardError)
          default:
            Issue.record("Unexpected terminal outcome.")
          }
          return
        default:
          continue
        }
      }
      Issue.record("The request ended without an answer.")
    }
  }
#endif
