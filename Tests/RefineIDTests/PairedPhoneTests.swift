// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD

  import CardCore
  import CryptoKit
  import Foundation
  import RappEngine
  import Testing

  @testable import RefineIDTestHost

  /// The phone the identity row names (RAPP v26.12.29 §4.6).
  @Suite(.serialized)
  @MainActor
  internal struct PairedPhoneTests {
    /// When the older of two pairings was made, in milliseconds since the
    /// Unix epoch.
    private static let olderCreation: UInt64 = 1_000

    /// When the newer of two pairings was made.
    private static let newerCreation: UInt64 = 2_000

    /// A requester's pairing with a phone of its own keys.
    private static func makePairing(createdAt: UInt64) throws -> RappPairRecord {
      let local = Curve25519.KeyAgreement.PrivateKey()
      let remote = Curve25519.KeyAgreement.PrivateKey()
      return try PairRecordFixture.makePairRecord(
        localStaticPrivate: local.rawRepresentation,
        localStaticPublic: local.publicKey.rawRepresentation,
        localRole: .requester,
        remotePublicKey: remote.publicKey.rawRepresentation,
        createdAtMilliseconds: createdAt)
    }

    private static func store(_ pairing: RappPairRecord, in vault: RappDeviceVault) throws {
      try vault.insertPair(pairID: pairing.metadata().pairId, record: try pairing.encodedBytes())
    }

    @Test("The paired phone is the chosen usable pairing, else the newest; a forgotten one is none")
    internal func pairedPhoneIsTheUsablePairing() throws {
      let vault = RappDeviceVault()
      let older = try Self.makePairing(createdAt: Self.olderCreation)
      let newer = try Self.makePairing(createdAt: Self.newerCreation)
      try Self.store(older, in: vault)
      try Self.store(newer, in: vault)
      #expect(PersistentTokenRegistry.pairedPhoneID(in: vault) == newer.metadata().pairId)

      try vault.selectPair(pairID: older.metadata().pairId)
      #expect(PersistentTokenRegistry.pairedPhoneID(in: vault) == older.metadata().pairId)

      try RappPairRevocation.revoke(older, in: vault, clock: RappPlatformClock())
      #expect(PersistentTokenRegistry.pairedPhoneID(in: vault) == newer.metadata().pairId)

      try RappPairRevocation.revoke(newer, in: vault, clock: RappPlatformClock())
      #expect(PersistentTokenRegistry.pairedPhoneID(in: vault) == nil)
    }

    #if os(iOS)
      @Test("Removing a shared identity targets only the phone that supplied the name")
      internal func removeOnlyDisplayedPhone() async throws {
        try #require(TestCredentialEnvironment.isTestMode)
        let vault = RappDeviceVault()
        let displayed = try Self.makePairing(createdAt: Self.olderCreation)
        let other = try Self.makePairing(createdAt: Self.newerCreation)
        try Self.store(displayed, in: vault)
        try Self.store(other, in: vault)

        let displayedID = displayed.metadata().pairId
        try vault.selectPair(pairID: displayedID)
        let model = RappPairingModel(vault: vault)
        let target = try #require(PersistentTokenRegistry.pairedPhoneID(in: vault))
        #expect(target == displayedID)
        await model.forget(pairID: target)
        #expect(try vault.activePairIDs() == [other.metadata().pairId])
        #expect(PersistentTokenRegistry.pairedPhoneID(in: vault) == other.metadata().pairId)
      }
    #endif
  }

#endif
