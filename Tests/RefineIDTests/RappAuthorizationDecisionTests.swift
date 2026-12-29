// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  @Suite("RAPP authorization decision and PIN custody")
  internal struct RappAuthorizationDecisionTests {
    private static let pin1Digits = "1234"
    private static let pin2Digits = "123456"

    #if os(iOS) && REFINEID_LOCAL_CARD
      @Test
      internal func signingCannotReuseAPersonalPrimeForAuthorization() throws {
        let first = try #require(Pin1Entry(digits: Self.pin1Digits))
        let second = try #require(Pin2Entry(digits: Self.pin2Digits))
        func parameters(_ pin: RappCardExecutor.SigningPin) -> RappCardExecutor.SignParameters {
          RappCardExecutor.SignParameters(
            cardAccessNumber: nil, pin: pin, keyProfile: .ecdsaP256,
            algorithm: .ecdsaSHA256, digest: Data("digest".utf8))
        }
        let signing = parameters(.pin2(second))
        #expect(signing.qualified)
        #expect(!signing.permitsPersonalPrime)
        var login = parameters(.enteredPin1(first))
        #expect(login.permitsPersonalPrime)
        login.expectedLeaf = RappCertificateFingerprint(certificate: Data("bound login".utf8))
        #expect(!login.permitsPersonalPrime)
      }

      @Test
      internal func bothLoginActionsCanStartBoundCustody() throws {
        let entry = try #require(Pin1Entry(digits: Self.pin1Digits))
        let card = try #require(RappCertificateFingerprint(certificate: Data("test card".utf8)))
        let outcome = RappCardExecutor.BrowserAuthenticationOutcome(
          outcome: .result(Data("answer".utf8)), preVerifyProbe: .verified,
          pristineAllowance: RetryCount.pristineAllowance, authenticatedCard: card)
        let fresh = RappCardExecutor.SigningPin.enteredPin1(entry)
        let custody = HeldPin1()
        let scope = HeldPin1.Scope(
          pairID: Data("test peer".utf8), card: card, route: .antenna(UUID()))
        custody.openedField(UUID())
        for action in [RappOperationDriver.OperationKind.browserAuthenticate, .webEidAuthenticate] {
          custody.clear()
          custody.settle(
            outcome.pin1Settlement(spending: fresh, for: action),
            for: scope, startingEpoch: custody.epoch)
          let lease = try #require(custody.lease(for: scope))
          #expect(custody.entry(for: lease) === entry)
          let held = RappCardExecutor.SigningPin.heldPin1(lease)
          #expect(held.matches(card))
          guard case .probed = outcome.pin1Settlement(spending: held, for: action) else {
            Issue.record("Reusing a lease cannot create a new one")
            return
          }
        }
      }
    #endif

    @Test(
      "Types reachable from authorization decision do not conform to string conversion protocols")
    internal func nonConvertibleCredentialTypes() {
      #expect(!(RappAuthorizationDecision.self is CustomStringConvertible.Type))
      #expect(!(Pin1Entry.self is CustomStringConvertible.Type))
      #expect(!(Pin2Entry.self is CustomStringConvertible.Type))

      #expect(!(RappAuthorizationDecision.self is CustomDebugStringConvertible.Type))
      #expect(!(Pin1Entry.self is CustomDebugStringConvertible.Type))
      #expect(!(Pin2Entry.self is CustomDebugStringConvertible.Type))
    }

    @Test("String interpolation and reflection of authorization decision omit credentials")
    internal func stringInterpolationDoesNotDiscloseDigits() throws {
      let pin1 = try #require(Pin1Entry(digits: Self.pin1Digits))
      let decision1 = RappAuthorizationDecision.approvedBrowserAuthentication(pin1: pin1)

      let pin2 = try #require(Pin2Entry(digits: Self.pin2Digits))
      let decision2 = RappAuthorizationDecision.approvedDocumentSignature(pin2: pin2)

      #expect(!String(describing: decision1).contains(Self.pin1Digits))
      #expect(!String(describing: pin1).contains(Self.pin1Digits))
      #expect(!String(describing: decision2).contains(Self.pin2Digits))
      #expect(!String(describing: pin2).contains(Self.pin2Digits))

      #expect(!String(format: "%@", String(describing: decision1)).contains(Self.pin1Digits))
      #expect(!String(format: "%@", String(describing: decision2)).contains(Self.pin2Digits))

      #expect(decision1.summary == "approvedBrowserAuthentication")
      #expect(decision2.summary == "approvedDocumentSignature")
      #expect(RappAuthorizationDecision.denied.summary == "denied")

      #expect(Mirror(reflecting: pin1).children.isEmpty)
      #expect(Mirror(reflecting: pin2).children.isEmpty)
    }
  }
#endif
