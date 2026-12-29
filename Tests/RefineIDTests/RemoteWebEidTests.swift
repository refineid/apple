// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  @testable import CardCore
  import CryptoKit
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @MainActor
  internal struct RemoteWebEidTests {
    private typealias Binding = RappHeldRequesterSession.CardBinding

    #if os(iOS)
      private static func login(for request: WebEidBridgeRequest) throws -> RemoteWebEidLogin {
        let key = P256.Signing.PrivateKey()
        let der = try MockCardCertificate.makeCertificate(
          key: key, commonName: "Synthetic Identity", organizationName: nil,
          serialNumber: MockCardCertificate.defaultSerialNumber, role: .authentication)
        let auth = try #require(
          CertBundle(leafDER: der, issuerDER: nil, role: .authentication))
        let pair = try #require(PersistentTokenPairing(pairID: Data("pair-identifier!".utf8)))
        let fingerprint = try #require(RappCertificateFingerprint(certificate: der))
        let binding = try #require(Binding.observing(.present(fingerprint), after: nil))
        var reader = try #require(RemoteDocumentReader(pairing: pair, authentication: auth))
        let confirmed = reader.confirm(session: pair, fingerprint: fingerprint, at: Date())
        #expect(confirmed)
        let selection = try #require(
          RemoteDocumentReader.Selection(reader: reader, binding: binding))
        return try #require(RemoteWebEidLogin(selection: selection, command: request.command))
      }
    #endif

    @Test
    internal func aRetapEndsTheOriginalBinding() throws {
      let leaf = try #require(RappCertificateFingerprint(certificate: Data("first".utf8)))
      let other = try #require(RappCertificateFingerprint(certificate: Data("second".utf8)))
      let first = try #require(Binding.observing(.present(leaf), after: nil))
      #expect(Binding.observing(.present(leaf), after: first) == first)
      #expect(Binding.observing(.present(other), after: first) != first)
      let absent = Binding.observing(.absent, after: first)
      #expect(absent == nil)
      #expect(Binding.observing(.present(leaf), after: absent) != first)
    }

    @Test
    internal func onlyTheOriginalLeafCanAnswerTheBrowserChallenge() throws {
      let key = P256.Signing.PrivateKey()
      let der = try MockCardCertificate.makeCertificate(
        key: key, commonName: "Synthetic Identity", organizationName: nil,
        serialNumber: MockCardCertificate.defaultSerialNumber, role: .authentication)
      let auth = try #require(
        CertBundle(leafDER: der, issuerDER: nil, role: .authentication))
      let pair = try #require(PersistentTokenPairing(pairID: Data("pair-identifier!".utf8)))
      let fingerprint = try #require(RappCertificateFingerprint(certificate: der))
      let binding = try #require(Binding.observing(.present(fingerprint), after: nil))
      var reader = try #require(RemoteDocumentReader(pairing: pair, authentication: auth))
      let command = WebEidCommand.authenticate(
        origin: try #require(WebEidOrigin("https://example.test")),
        challengeNonce: String(repeating: "A", count: WebEidValues.minimumChallengeNonceLength),
        lang: "et")
      #expect(RemoteDocumentReader.Selection(reader: reader, binding: binding) == nil)
      let confirmed = reader.confirm(session: pair, fingerprint: fingerprint, at: Date())
      #expect(confirmed)
      let selected = try #require(RemoteDocumentReader.Selection(reader: reader, binding: binding))
      let login = try #require(RemoteWebEidLogin(selection: selected, command: command))
      #expect(login.selection.authentication == auth)
      guard
        case .webEidAuthentication(let bound, _, .ecdsaSHA256, let digest) = login
          .operation,
        case .authenticate(let site, let nonce, _) = command
      else {
        Issue.record("Web eID must request a fresh PIN")
        return
      }
      #expect(bound.origin == site.value)
      #expect(bound.certificate == fingerprint)
      #expect(
        digest
          == WebEidCrypto.authenticationDigest(
            origin: site, challengeNonce: nonce, hashFunction: .sha256))
      let payload = try #require(
        WebEidCrypto.authenticationSignedPayload(
          origin: site, challengeNonce: nonce, hashFunction: .sha256))
      let signature = try key.signature(for: payload).rawRepresentation
      #expect(login.verifiedResponse(signature) != nil)
      #expect(login.verifiedResponse(Data(signature.reversed())) == nil)
      let other = try #require(RappCertificateFingerprint(certificate: Data("replacement".utf8)))
      let replacement = try #require(Binding.observing(.present(other), after: binding))
      #expect(RemoteDocumentReader.Selection(reader: reader, binding: replacement) == nil)
      reader.retain()
      #expect(RemoteDocumentReader.Selection(reader: reader, binding: binding) == nil)
    }

    #if os(iOS)
      @Test
      internal func originAppearsOnlyAfterUnlock() throws {
        let origin = try #require(WebEidOrigin("https://example.test:8443"))
        let prompt = RappAuthorizationRequest(
          requestID: "one", requester: "Computer", action: .webEidAuthentication(origin: origin),
          documentNames: [], notice: nil)
        let locked = RappUnlockWait(
          requestID: prompt.requestID, requester: prompt.requester, action: prompt.action)
        #expect(prompt.message.contains(origin.value))
        #expect(!locked.message.contains(origin.value))
      }
    #endif

    #if os(iOS)
      @Test("An iPad waking for Safari waits for the phone and never starts a local operation")
      internal func waitForConfirmation() async throws {
        let (dir, store) = try IOSWebEidCoordinatorTests.makeTempBridgeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let request = try IOSWebEidCoordinatorTests.makeAuthRequest()
        let login = try Self.login(for: request)
        let coordinator = IOSWebEidCoordinatorTests.makeCoordinator(
          store: store, notifyResponse: { _ = () },
          executor: { _, _, _, _, _ in
            Issue.record("A pending phone request reached the local card")
            return .failure(.cardError)
          })
        let session = IOSWebEidCoordinator.ActiveSession(
          request: request, numbering: .estonian2025,
          pinLengths: .notListed(numbering: .estonian2025),
          hasStoredCardAccessNumber: false, requiresCardAccessNumberEntry: true, isBusy: false)
        coordinator.phase = .completed(origin: "https://example.test", title: "Done")
        let outgoing = coordinator.presentedNonce
        var waiting = true
        coordinator.resolvePhone(for: session) {
          defer { waiting = false }
          return waiting ? .waiting : .ready(login)
        }
        guard case .prompting(let pending) = coordinator.phase else {
          Issue.record("Expected a pending phone")
          return
        }
        coordinator.handleSheetDismissed(for: outgoing)
        #expect(pending.waitingForPhone)
        #expect(!coordinator.isPresented)
        coordinator.submit(pin: nil, cardAccessNumber: nil, transport: .reader)
        await coordinator.executionTask?.value
        guard case .prompting(let confirmed) = coordinator.phase else {
          Issue.record("Expected a website confirmation")
          return
        }
        #expect(!confirmed.waitingForPhone)
        coordinator.handleSheetDismissed(for: outgoing)
        #expect(confirmed.phone == login)
        #expect(coordinator.isPresented)
        #expect(store.takeResponse(nonce: request.nonce) == nil)
        coordinator.handleSheetDismissed(for: request.nonce)
        #expect(store.takeResponse(nonce: request.nonce)?.error?.code == .userCancelled)
      }

      @Test("A protocol violation gives guidance only to the holder")
      internal func localUpdateHint() throws {
        let (dir, store) = try IOSWebEidCoordinatorTests.makeTempBridgeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let coordinator = IOSWebEidCoordinatorTests.makeCoordinator(
          store: store, notifyResponse: { _ = () },
          executor: { _, _, _, _, _ in .failure(.cardError) })
        for failure in [WebEidCardFailure.protocolViolation, .cardError] {
          let request = try IOSWebEidCoordinatorTests.makeAuthRequest()
          var session = IOSWebEidCoordinator.ActiveSession(
            request: request, numbering: .estonian2025,
            pinLengths: .notListed(numbering: .estonian2025),
            hasStoredCardAccessNumber: false, requiresCardAccessNumberEntry: false, isBusy: true)
          session.phone = try Self.login(for: request)
          coordinator.phase = .prompting(session)
          coordinator.finishPhoneFailure(failure, session: session)
          let response = try #require(store.takeResponse(nonce: request.nonce))
          #expect(response.error?.code == .nativeFatal)
          #expect(response.error?.message == "Remote card operation failed")
          let expected: IOSWebEidCoordinator.Phase =
            failure == .protocolViolation ? .checkForUpdates(request.nonce) : .idle
          #expect(coordinator.phase == expected)
        }
      }

      @Test("A missing phone fails the website request without a second warning")
      internal func websiteReceivesFailureWithoutSheet() async throws {
        let (dir, store) = try IOSWebEidCoordinatorTests.makeTempBridgeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let request = try IOSWebEidCoordinatorTests.makeAuthRequest()
        let coordinator = IOSWebEidCoordinatorTests.makeCoordinator(
          store: store, notifyResponse: { _ = () },
          executor: { _, _, _, _, _ in .failure(.cardError) })
        let session = IOSWebEidCoordinator.ActiveSession(
          request: request, numbering: .estonian2025,
          pinLengths: .notListed(numbering: .estonian2025),
          hasStoredCardAccessNumber: false, requiresCardAccessNumberEntry: true, isBusy: false)
        var first = true
        coordinator.resolvePhone(for: session) {
          defer { first = false }
          return first ? .waiting : .unavailable
        }
        #expect(!coordinator.isPresented)
        await coordinator.executionTask?.value
        #expect(coordinator.phase == .idle)
        #expect(store.takeResponse(nonce: request.nonce)?.error?.code == .nativeFatal)
        #expect(store.takeResponse(nonce: request.nonce) == nil)
      }

      @Test("Cancelling discovery never opens a later prompt")
      internal func cancelPhoneDiscovery() async throws {
        let (dir, store) = try IOSWebEidCoordinatorTests.makeTempBridgeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let request = try IOSWebEidCoordinatorTests.makeAuthRequest()
        let coordinator = IOSWebEidCoordinatorTests.makeCoordinator(
          store: store, notifyResponse: { _ = () },
          executor: { _, _, _, _, _ in .failure(.cardError) })
        let session = IOSWebEidCoordinator.ActiveSession(
          request: request, numbering: .estonian2025,
          pinLengths: .notListed(numbering: .estonian2025),
          hasStoredCardAccessNumber: false, requiresCardAccessNumberEntry: true, isBusy: false)
        coordinator.resolvePhone(for: session) { .waiting }
        await Task.yield()
        coordinator.cancel()
        await coordinator.executionTask?.value
        #expect(coordinator.phase == .idle)
        #expect(store.takeResponse(nonce: request.nonce)?.error?.code == .userCancelled)
        #expect(store.takeResponse(nonce: request.nonce) == nil)
      }
    #endif
  }
#endif
