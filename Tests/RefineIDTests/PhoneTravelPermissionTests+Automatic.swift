// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  #if os(iOS)
    import CryptoKit
  #endif
  import Foundation
  import RappEngine
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  extension PhoneTravelPermissionTests {
    internal func operation() throws -> RappOperationIdentifier {
      var identifier = UUID().uuid
      let bytes = withUnsafeBytes(of: &identifier) { Data($0) }
      return try #require(RappOperationIdentifier(bytes))
    }

    private func automatic(_ attempt: Attempt, saved: Bool) async throws {
      var announcements = 0
      let answer = try await permission.decide(
        attempt, savedAccess: saved,
        automatic: { announcements += 1 },
        enter: {
          Issue.record("Available local access must not open a CAN prompt")
          return nil
        })
      guard case .useLocalAccess? = answer else {
        Issue.record("Expected an automatic decision")
        return
      }
      #expect(announcements == 1)
      #expect(permission.approve(attempt))
    }

    private func openedReader() throws -> Source {
      let card = LocalInsertion(
        observation: ReaderSlotObservation(
          name: "Reader", state: .validCard, answerToReset: CardAnswers.thalesV51))
      model.registry.replace([card])
      let owner = try #require(model.registry.attachment(for: card))
      owner.remember(
        try #require(
          CardAccessNumber(
            digits: String(repeating: "1", count: CardAccessNumber.digitCount))))
      return Source(
        session: session, pairing: pairing, route: model.registry.sessionRoute, certificate: nil,
        confirmedStream: true)
    }

    @Test
    internal func automaticAccessRequiresTheMatchingRegistrationOrContinuousReader() async throws {
      let identity = Source(
        session: session, pairing: pairing, route: .antenna(UUID()), certificate: fingerprint,
        confirmedStream: false, registration: .init(generation: UUID(), reader: nil))
      try await automatic(begin(identity, .details), saved: true)
      let reader = try openedReader()
      try await automatic(begin(reader, .details), saved: false)
      try approveDetails(reader)
      try await automatic(begin(reader, portrait), saved: false)
      model.registry.replace([])
      for (target, saved) in [(identity, false), (reader, true)] {
        let request = try begin(target, .details)
        var entries = 0
        let decision = try await permission.decide(
          request, savedAccess: saved,
          automatic: { Issue.record("No local access for this source") },
          enter: {
            entries += 1
            return nil
          })
        #expect(entries == 1 && decision == nil)
        #expect(!permission.permits(request))
      }
    }

    @Test
    internal func automaticAccessCannotRenewItsBorrowDuringApproval() async throws {
      let reader = try openedReader()
      let request = try begin(reader, .details)
      let owner = try #require(model.registry.travelAttachment(on: reader.route))
      let number = try #require(owner.accessNumber)
      let answer = try await permission.decide(
        request, savedAccess: false,
        automatic: {
          owner.refused(number)
          owner.remember(number)
        },
        enter: { nil })
      #expect(answer == nil)
      #expect(!permission.permits(request))
    }

    @Test
    internal func refusedReaderNumberRequiresFreshEntryForAnApprovedImage() async throws {
      let reader = try openedReader()
      try approveDetails(reader)
      let owner = try #require(model.registry.travelAttachment(on: reader.route))
      let number = try #require(owner.accessNumber)
      owner.refused(number)
      let photo = try begin(reader, portrait)
      let answer = try await permission.decide(
        photo, savedAccess: false,
        automatic: { Issue.record("Refused number was reused") },
        enter: { .entered(number) })
      guard case .entered? = answer else {
        Issue.record("Expected a fresh local entry")
        return
      }
      #expect(permission.approve(photo))
      #expect(photo.payload?.expectedSecurityObject != nil)
    }

    @Test
    internal func interruptionWhileReportingAutomaticApprovalCannotStartARead() async throws {
      let target = try openedReader()
      try approveDetails(target)
      let image = try begin(target, signature)
      let decision = try await permission.decide(
        image, savedAccess: false,
        automatic: { permission.interruptReader() },
        enter: {
          Issue.record("Unexpected prompt")
          return nil
        })
      #expect(decision == nil)
      #expect(!permission.approve(image))
      #expect(try begin(target, signature).image == nil)
    }

    @Test
    internal func sameLeafAfterRegistrationReplacementCannotInheritReaderAccess() throws {
      let route = try source().route
      func registered() -> Source {
        Source(
          session: session, pairing: pairing, route: route, certificate: fingerprint,
          confirmedStream: true, registration: .init(generation: UUID(), reader: nil))
      }
      try approveDetails(registered())
      #expect(try begin(registered(), portrait).prior == nil)
    }

    @Test(arguments: [false, true])
    internal func openingAPassportWhileClosingNfcCannotRetargetARequest(
      replacing: Bool
    ) async throws {
      model.registry.replace([])
      let route = model.registry.sessionRoute
      let source = Source(
        session: session, pairing: pairing, route: route, certificate: nil, confirmedStream: true)
      if replacing { try primePassport(matched: true, terminal: nil) }
      let selected = permission.select(source)
      #expect((selected.passport != nil) == replacing)

      // A new local read during closeSession can have even the same EF.SOD and antenna.
      try primePassport(matched: true, terminal: nil)
      let reopened = try #require(model.openPassport(on: route))
      #expect(selected.passport != reopened)
      let attempt = permission.begin(selected, operation: try operation(), fields: .details)
      let answer = try await permission.decide(
        attempt, savedAccess: false,
        automatic: { Issue.record("A different read must not be approved") },
        enter: {
          Issue.record("A different read must not receive the previous request")
          return nil
        })
      #expect(answer == nil)
      #expect(!permission.approve(attempt))
    }

    @Test
    internal func readerInterruptionLeavesAntennaRequestPending() throws {
      let target = Source(
        session: session, pairing: pairing, route: .antenna(UUID()), certificate: nil,
        confirmedStream: false)
      let attempt = try begin(target, .details)
      #expect(permission.interruptReader() == nil)
      #expect(permission.awaitingDecision(attempt))
    }

    #if os(iOS)
      private func promptCoordinator() throws -> RappConnectionCoordinator {
        let local = Curve25519.KeyAgreement.PrivateKey()
        let pair = try PairRecordFixture.makePairRecord(
          localStaticPrivate: local.rawRepresentation,
          localStaticPublic: local.publicKey.rawRepresentation,
          localRole: .proxy,
          remotePublicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
        let (_, output) = AsyncStream<Data>.makeStream()
        return try RappConnectionCoordinator(
          role: .proxy, pair: pair, displayName: #require(RappDisplayName("Reader")),
          transport: RappClosureFrameTransport(
            sender: { output.yield($0) }, closer: { output.finish() }),
          maximumLifetimeMilliseconds: RappRequesterPolicy.interactive
            .maximumOperationLifetimeMilliseconds)
      }

      @Test(arguments: [false, true], [false, true])
      internal func readerInterruptionDeclinesOnlyItsOwnPendingCanPrompt(
        sameSession: Bool, sameOperation: Bool
      ) async throws {
        let disclosure = TravelDisclosure()
        let reader = try source()
        let attempt = disclosure.phone.begin(reader, operation: try operation(), fields: .details)
        let otherOperation = try operation()
        let prompt = TravelDisclosure.Prompt(
          session: sameSession ? reader.session : UUID(),
          operation: sameOperation ? attempt.operation : otherOperation,
          device: "Requester", fields: .details, hasAccess: false)
        let coordinator = try promptCoordinator()
        let waiting = Task { await disclosure.ask(prompt, coordinator: coordinator) }
        defer {
          waiting.cancel()
          disclosure.endPresentation()
        }
        for _ in 0..<200 where disclosure.prompt == nil {
          try await Task.sleep(for: .milliseconds(5))
        }
        try #require(disclosure.prompt === prompt)
        disclosure.interruptReader()
        #expect(!disclosure.phone.awaitingDecision(attempt))
        if sameSession, sameOperation {
          try #require(disclosure.prompt == nil)
        } else {
          #expect(disclosure.prompt === prompt)
          disclosure.resolve(prompt.identifier, allow: false, entered: nil)
        }
        let answer = await waiting.value
        #expect(answer == nil)
      }
    #endif

    @Test
    internal func aMissingOrIncompleteLocalCountRequiresAnotherRead() throws {
      model.registry.replace([])
      let target = Source(
        session: session, pairing: pairing, route: model.registry.sessionRoute, certificate: nil,
        confirmedStream: true)
      let partial = TravelDocumentProgress(accepted: 1, total: 2)
      for count in [nil, partial] {
        try primePassport(matched: true, terminal: count)
        let attempt = try begin(target, .details)
        #expect(permission.approve(attempt))
        #expect(permission.openRead(for: attempt) == nil)
        #expect(permission.passportAccess(for: attempt) != nil)
      }
    }

    @Test
    internal func immediatePassportResponseUsesOnlyOneVerifiedRead() async throws {
      model.registry.replace([])
      let target = Source(
        session: session, pairing: pairing, route: model.registry.sessionRoute, certificate: nil,
        confirmedStream: true)
      let bytes = 240
      try primePassport(matched: true, terminal: .init(accepted: bytes, total: bytes))
      let selection = RappTravelDetail.documentNumber.selection
      let request = try #require(RappTravelRequest(fields: selection))
      let attempt = try begin(target, selection)
      try await automatic(attempt, saved: false)
      let ready = try #require(
        TravelTransfer.openPassport(request, approval: attempt, permission: permission))
      #expect(ready.progress.accepted == bytes && ready.progress.total == bytes)
      #expect(ready.capture.result.details.keys.count == 1)
      #expect(ready.capture.result.details[.documentNumber] != nil)
      #expect(ready.capture.result.portrait == nil && ready.capture.result.signature == nil)
      let bound = try #require(RappTravelRequest(fields: selection, certificate: fingerprint))
      #expect(TravelTransfer.openPassport(bound, approval: attempt, permission: permission) == nil)
      let image = try #require(RappTravelRequest(fields: portrait))
      let next = try begin(target, portrait)
      try await automatic(next, saved: false)
      #expect(TravelTransfer.openPassport(image, approval: next, permission: permission) == nil)
      #expect(permission.passportAccess(for: next) != nil)
      model.clearAll()
      #expect(permission.openRead(for: next) == nil)
      #expect(permission.passportAccess(for: next) == nil)
    }
  }
#endif
