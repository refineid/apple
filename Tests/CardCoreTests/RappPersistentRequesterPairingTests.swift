// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(MultipeerConnectivity) && canImport(RappEngine)
  @testable import CardCore
  import CryptoKit
  import Foundation
  import RappEngine
  import Testing

  /// The pairing a token configuration names is read from the vault when
  /// the request runs, so only a pairing the vault still holds is used.
  @Suite("The pairing a persistent request runs over")
  internal struct RappPersistentRequesterPairingTests {
    private static let namespace = "fi.refineid.test.persistentpairing"

    private static func makeVault() -> RappDeviceVault {
      RappDeviceVault(accessGroup: nil, servicePrefix: "\(namespace).\(UUID().uuidString)")
    }

    private static func leaf() throws -> CertBundle {
      let der = try MockCardCertificate.makeCertificate()
      return try #require(CertBundle(leafDER: der, issuerDER: nil, role: .authentication))
    }

    private static func makeRecord() throws -> RappPairRecord {
      let local = Curve25519.KeyAgreement.PrivateKey()
      let remote = Curve25519.KeyAgreement.PrivateKey()
      return try PairRecordFixture.makePairRecord(
        localStaticPrivate: local.rawRepresentation,
        localStaticPublic: local.publicKey.rawRepresentation,
        localRole: .requester,
        remotePublicKey: remote.publicKey.rawRepresentation)
    }

    @Test("Discovery may start empty, but a retap cannot rescue an earlier request")
    internal func firstConfirmation() throws {
      typealias Binding = RappHeldRequesterSession.CardBinding
      let fingerprint = try #require(RappCertificateFingerprint(certificate: Data("leaf".utf8)))
      let first = try #require(Binding.observing(.present(fingerprint), after: nil))
      let retap = try #require(Binding.observing(.present(fingerprint), after: nil))
      var state = RappPersistentRequesterClient.State()
      let accepted = [nil, first, first, nil, retap].map { state.observe($0) }
      #expect(accepted == [true, true, true, false, false])
    }

    @Test("Only the selected pairing, current token leaf and its own profile authorize TLS")
    internal func boundToken() throws {
      let vault = Self.makeVault()
      defer { _ = try? vault.deleteServiceNamespace(Self.namespace) }
      let record = try Self.makeRecord()
      let pairID = record.metadata().pairId
      try vault.insertPair(pairID: pairID, record: try record.encodedBytes())
      let pairing = try #require(PersistentTokenPairing(pairID: pairID))
      let leaf = try Self.leaf()
      let client = RappPersistentRequesterClient(
        pairing: pairing, authentication: leaf, vault: vault)
      let fingerprint = try #require(RappCertificateFingerprint(certificate: leaf.leafDER))
      let other = try #require(RappCertificateFingerprint(certificate: Data("other".utf8)))
      typealias Binding = RappHeldRequesterSession.CardBinding
      let binding = try #require(Binding.observing(.present(fingerprint), after: nil))
      #expect(client.accepts(binding))
      #expect(!binding.confirms(leaf, at: .distantFuture))
      let replaced = try #require(Binding.observing(.present(other), after: binding))
      #expect(!client.accepts(replaced))
      let profile = RappOperationDriver.KeyProfile(leaf.keyProfile)
      let operation = RappRequesterOperation.browserAuthentication(
        displayContext: "browser", keyProfile: profile, algorithm: .ecdsaSHA256,
        digest: Data("digest".utf8))
      try vault.selectPair(pairID: pairID)
      #expect(client.isSelected(operation))
      #expect(!client.isSelected(.readSignatureCertificate))
      #expect(
        !client.isSelected(
          .browserAuthentication(
            displayContext: "browser", keyProfile: profile == .ecdsaP256 ? .ecdsaP384 : .ecdsaP256,
            algorithm: .ecdsaSHA256, digest: Data("digest".utf8))))
      try vault.clearSelectedPair()
      #expect(!client.isSelected(operation))
    }

    @Test("The named pairing is loaded whole from the vault")
    internal func namedPairingLoads() async throws {
      let vault = Self.makeVault()
      defer { _ = try? vault.deleteServiceNamespace(Self.namespace) }
      let record = try Self.makeRecord()
      let pairID = record.metadata().pairId
      try vault.insertPair(pairID: pairID, record: try record.encodedBytes())
      let pairing = try #require(PersistentTokenPairing(pairID: pairID))
      let client = RappPersistentRequesterClient(
        pairing: pairing, authentication: try Self.leaf(), vault: vault)

      let resolved = try #require(try await client.resolvedPair())
      #expect(try resolved.encodedBytes() == record.encodedBytes())
    }

    @Test("A named pairing the vault no longer holds is not used")
    internal func removedPairingIsRefused() async throws {
      let vault = Self.makeVault()
      defer { _ = try? vault.deleteServiceNamespace(Self.namespace) }
      let record = try Self.makeRecord()
      let pairID = record.metadata().pairId
      try vault.insertPair(pairID: pairID, record: try record.encodedBytes())
      try vault.revokePair(pairID: pairID, revokedAtMilliseconds: 0)
      let pairing = try #require(PersistentTokenPairing(pairID: pairID))
      let client = RappPersistentRequesterClient(
        pairing: pairing, authentication: try Self.leaf(), vault: vault)

      await #expect(throws: RappBindingError.PairNotFound) {
        _ = try await client.resolvedPair()
      }
    }
  }
#endif
