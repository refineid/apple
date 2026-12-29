// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS) && REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
  import CryptoKit
  import Foundation
  import RappEngine
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  @Suite
  internal struct PhoneScsRequestTests {
    /// Public files and a synthetic signature.
    ///
    /// Record only command roles.
    private final class Card: CardChannel {
      private static let instruction = 1
      private static let reference = 3
      private static let lastTry = Data([0x63, 0xC1])
      private let files: FileSystemCardChannel
      private let signature: Data
      private let hashCommand: Data
      private let signCommand: Data
      private(set) var verifications: [CredentialRole] = []
      private(set) var signatures = 0
      var reduced = false
      var activated = true
      var beforeSignature: (() -> Void)?

      var readChunkLength: ReadChunkLength { .plain }

      init(authentication: Data, signing: Data, signature: Data, digest: Data) throws {
        self.signature = signature
        hashCommand = CommandApdu.loadExternalHash(digest).encoded
        let length = try #require(CardKeyProfile.ecdsaP256.expectedSignatureLength)
        signCommand = CommandApdu.computeSignatureOverLoadedHash(exactLength: length).encoded
        files = FileSystemCardChannel(files: [
          (.authCertificate, authentication), (.signatureCertificate, signing),
        ])
      }

      func transmit(_ payload: Data) -> Data {
        for role in [CredentialRole.pin1, .pin2] {
          if payload == CommandApdu.readRetryCounter(role: role, references: .citizen).encoded {
            return reduced ? Self.lastTry : files.transmit(payload)
          }
          if payload
            == CommandApdu.readCredentialAttributes(role: role, references: .citizen).encoded
          {
            let change =
              activated ? FineidValues.pinChangedFlagChanged : FineidValues.pinChangedFlagUnchanged
            return Data([
              FineidValues.pinChangedTagHigh, FineidValues.pinChangedTagLow,
              FineidValues.pinChangedLength, change,
            ]) + files.transmit(payload)
          }
        }
        if payload[Self.instruction] == Iso7816Values.insVerify {
          verifications.append(
            payload[Self.reference] == FineidValues.reference(for: .pin1) ? .pin1 : .pin2)
        }
        if payload == hashCommand { beforeSignature?() }
        if payload == signCommand {
          signatures += 1
          return signature + files.transmit(payload)
        }
        return files.transmit(payload)
      }
    }

    private struct Fixture {
      let custodian = ScsCustodian()
      let request: PhoneScsRequest
      let card: Card
      let signature: Data

      init(qualified: Bool) throws {
        let key = P256.Signing.PrivateKey()
        let leaf = try MockCardCertificate.makeCertificate(
          key: key, commonName: "Synthetic Holder", organizationName: nil,
          serialNumber: MockCardCertificate.defaultSerialNumber,
          role: qualified ? .qualifiedSignature : .authentication)
        let identity = qualified ? try MockCardCertificate.makeCertificate() : leaf
        let auth = try #require(
          CertBundle(leafDER: identity, issuerDER: nil, role: .authentication))
        let authentication = try #require(RappCertificateFingerprint(certificate: identity))
        let selected = try #require(RappCertificateFingerprint(certificate: leaf))
        let lifetime = PhonePersistentTokenRelay.SigningLifetime()
        let signing = PhonePersistentTokenRelay.SigningOffer(
          epoch: UUID(), authentication: authentication, signing: selected,
          der: leaf, expires: auth.validity.upperBound, deferred: nil)
        let selection = PhoneScsRequest.Selection(
          lifetime: lifetime, authentication: auth, signing: qualified ? signing : nil,
          registration: nil)
        let nonce = Data(repeating: UInt8(ascii: "a"), count: ScsValues.nonceMinimumLength)
        let origin = "https://example.test:8443"
        let message =
          qualified ? Data("Synthetic document".utf8) : Data((origin + ";").utf8) + nonce
        let digest = Data(SHA256.hash(data: message))
        let binding = RappScsBinding(
          origin: origin, kind: qualified ? .signature : .authentication,
          authenticationFingerprint: authentication, certificateFingerprint: selected,
          form: qualified ? .document : .challenge(nonce: nonce))
        let operation = RappOperationDriver.Operation(
          RappOperationDescriptor(
            kind: .scsSign, displayContext: origin, keyProfile: .ecdsaP256, algorithm: .ecdsaSha256,
            digest: digest, certificate: authentication, scs: binding))
        var identifier = UUID().uuid
        let turn = try #require(
          RappOperationIdentifier(withUnsafeBytes(of: &identifier) { Data($0) }))
        let approval = try custodian.prepare(
          operationID: turn, operation: operation, certificates: (identity, leaf),
          epoch: lifetime.identifier, agreementDeadline: nil)
        request = try #require(
          PhoneScsRequest(
            identifier: turn, operation: operation, selection: selection, authorization: approval,
            token: WebEidCancellation()))
        signature = try key.signature(for: message).rawRepresentation
        card = try Card(
          authentication: identity, signing: leaf, signature: signature, digest: digest)
      }

      func execute(
        with operations: CardOperations, permission: RappCardExecutor.ScsPermission
      ) throws -> RappCardExecutor.Outcome {
        let pin: RappCardExecutor.SigningPin
        if request.action.requiresPin2 {
          pin = .pin2(try #require(Pin2Entry(digits: "123456")))
        } else {
          pin = .enteredPin1(try #require(Pin1Entry(digits: "1234")))
        }
        return RappCardExecutor.executeScs(
          request, pin: pin, operations: operations,
          context: .live(on: CredentialSessionBox(), source: .reader) { true },
          permission: permission)
      }

      func execute() throws -> RappCardExecutor.Outcome {
        try execute(with: CardOperations(channel: card), permission: .init(deadline: .max))
      }
    }

    @Test(arguments: [false, true])
    internal func signsWithOneFreshEntryEvenWhenStatusIsVerified(_ qualified: Bool) throws {
      let fixture = try Fixture(qualified: qualified)
      let outcome = try fixture.execute()
      #expect(outcome == .result(fixture.signature))
      #expect(fixture.card.verifications == [qualified ? CredentialRole.pin2 : .pin1])
      #expect(fixture.card.signatures == 1)
      try fixture.custodian.finish(fixture.request.authorization, signature: fixture.signature)
    }

    @Test(arguments: [false, true])
    internal func liveCounterOverridesVerifiedChannel(_ qualified: Bool) throws {
      let fixture = try Fixture(qualified: qualified)
      let operations = CardOperations(channel: fixture.card)
      let role: CredentialRole = qualified ? .pin2 : .pin1
      #expect(try operations.probeRetryCounter(role: role) == .verified)
      fixture.card.reduced = true
      let outcome = try fixture.execute(with: operations, permission: .init(deadline: .max))
      #expect(outcome == .refusedBeforeCredentialTransmit(.retryFloor(role, .refuseLowAttempts)))
      #expect(fixture.card.verifications.isEmpty)
    }

    @Test(arguments: [false, true])
    internal func rejectsReplacementInactivityAndWithdrawalBeforeVerify(_ qualified: Bool) throws {
      let fixture = try Fixture(qualified: qualified)
      let other = try Fixture(qualified: qualified)
      let result = try fixture.execute(
        with: CardOperations(channel: other.card), permission: .init(deadline: .max))
      #expect(result == .refusedBeforeCredentialTransmit(.keyOrAlgorithmMismatch))
      #expect(other.card.verifications.isEmpty)
      fixture.card.activated = false
      #expect(try !fixture.execute().isResult)
      fixture.card.activated = true
      fixture.request.selection.lifetime.revoke()
      #expect(try !fixture.execute().isResult)
      #expect(fixture.card.verifications.isEmpty)
    }

    @Test(arguments: [false, true])
    internal func lockExpiryAndCancellationBlockTheRelevantCommand(_ qualified: Bool) throws {
      let fixture = try Fixture(qualified: qualified)
      let operations = CardOperations(channel: fixture.card)
      let permission = RappCardExecutor.ScsPermission(deadline: .max)
      permission.phoneLocked()
      let locked = try fixture.execute(with: operations, permission: permission)
      #expect(locked == .refusedBeforeCredentialTransmit(.lockedBeforeCredential))
      let expired = try fixture.execute(with: operations, permission: .init(deadline: 0))
      #expect(expired == .refusedBeforeCredentialTransmit(.expiredBeforeCredential))
      #expect(fixture.card.verifications.isEmpty)
      fixture.card.beforeSignature = fixture.request.token.trip
      #expect(try fixture.execute() == .completionAmbiguous)
      #expect(fixture.card.verifications.count == 1)
      #expect(fixture.card.signatures == 0)
    }

    @Test
    internal func unrelatedApprovalsCannotAuthorizeEitherRole() throws {
      let first = try #require(Pin1Entry(digits: "1234"))
      let second = try #require(Pin2Entry(digits: "123456"))
      let login = RappAuthorizationDecision.approvedScsAuthentication(pin1: first)
      let signature = RappAuthorizationDecision.approvedScsSignature(pin2: second)
      let fresh = PhoneScsRequest.freshPin
      #expect(fresh(.authentication, login)?.role == .pin1)
      #expect(fresh(.qualified, signature)?.role == .pin2)
      #expect(fresh(.authentication, signature) == nil)
      #expect(fresh(.qualified, login) == nil)
      #expect(fresh(.authentication, .approvedBrowserAuthentication(pin1: first)) == nil)
      #expect(fresh(.qualified, .approvedDocumentSignature(pin2: second)) == nil)
    }

    @Test
    internal func displayShowsAllEvidenceOnlyOnTheUnlockedPhone() {
      let origin = "https://" + String(repeating: "long.example.", count: 15) + "test:8443"
      for step in [
        ScsApprovalDetails.Action.handshake(.authentication), .handshake(.qualified),
        .challenge, .cms, .document,
      ] {
        let details = ScsApprovalDetails(
          action: step, origin: origin, certificate: "leaf-fingerprint", algorithm: "SHA-384",
          digest: "consent-digest")
        let prompt = RappAuthorizationRequest(
          requestID: "one", requester: "Tablet", action: .scs(details), documentNames: [],
          notice: nil)
        let locked = RappUnlockWait(
          requestID: prompt.requestID, requester: prompt.requester, action: prompt.action)
        #expect(prompt.action.requiresPin2 == (details.purpose == .qualified))
        for evidence in [origin, details.digest, details.certificate, details.algorithm] {
          #expect(prompt.message.contains(evidence))
          #expect(!prompt.notificationMessage.contains(evidence))
          #expect(!locked.message.contains(evidence))
        }
      }
    }
  }
#endif
