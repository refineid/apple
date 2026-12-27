// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import Foundation
  import Security
  import Testing

  @testable import CardCore

  /// A later certificate read is valid only on its original registration.
  @Suite(.serialized, DssGateFixtureScope())
  internal struct PrimeStoreSignatureCertificateTests {
    private static func select(_ identity: PrimedIdentity) throws {
      let lookup = try #require(PrimeLookupIdentifier(answerToReset: Data("synthetic".utf8)))
      let status = PrimeStore.storeSelecting(identity, forLookup: lookup) { account in
        let written = CardCredentialStore.write(identity.can, account: account)
        guard written == errSecSuccess else { return written }
        return CardCredentialStore.write(account, account: CardCredentialStore.selectionAccount)
      }
      #expect(status == errSecSuccess)
    }

    @Test
    internal func repeatedSetupInvalidatesPendingSigningDiscovery() throws {
      defer {
        CardCredentialStore.forgetEveryCardAccessNumber()
        PrimeStore.forgetAll()
      }
      let chain = try CardAuthorityChainFixtures.make()
      let serial = try #require(ChipSerial(value: "XA1234567"))
      let identity = try #require(
        PrimedIdentity(
          can: "123456", certificate: chain.leaf, issuer: nil, chipSerial: serial,
          activationCheck: .passed, signingCheck: .onDemand, cardNumbering: .citizen))
      try Self.select(identity)
      let first = try #require(PrimeStore.registration)
      #expect(first.isCurrent)
      #expect(first.signingCheck == .onDemand)
      #expect(PrimeStore.selectedIdentity?.signatureCertDER == nil)
      try Self.select(identity)
      let second = try #require(PrimeStore.registration)
      #expect(!first.isCurrent)
      #expect(second.isCurrent)
      #expect(first.certificate == second.certificate)
      #expect(first.chip == second.chip)
      #expect(!first.restrictSigning(initialPin2: false))
      #expect(second.isCurrent)
      #expect(second.restrictSigning(initialPin2: true))
      #expect(!second.isCurrent)
      #expect(PrimeStore.registration?.signingCheck == .initialPin2)
      #expect(PrimeStore.registration?.certificate == chain.leaf)
      try Self.select(identity)
      let third = try #require(PrimeStore.registration)
      #expect(third.restrictSigning(initialPin2: false))
      #expect(PrimeStore.registration?.signingCheck == .unavailable)
      PrimeStore.forgetAll()
      #expect(!third.restrictSigning(initialPin2: false))
      #expect(PrimeStore.registration == nil)
    }
  }

#endif
