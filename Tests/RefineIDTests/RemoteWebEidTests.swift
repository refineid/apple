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
        serialNumber: MockCardCertificate.defaultSerialNumber)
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
      #expect(RemoteWebEidLogin(reader: reader, binding: binding, command: command) == nil)
      let confirmed = reader.confirm(session: pair, fingerprint: fingerprint, at: Date())
      #expect(confirmed)
      let login = try #require(
        RemoteWebEidLogin(reader: reader, binding: binding, command: command))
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
      #expect(RemoteWebEidLogin(reader: reader, binding: replacement, command: command) == nil)
      reader.retain()
      #expect(RemoteWebEidLogin(reader: reader, binding: binding, command: command) == nil)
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
  }
#endif
