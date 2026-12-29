// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Network
import RappEngine
import Testing

@testable import CardCore

/// Proves that session discovery publishes nothing stable, that rotating
/// hints and withdrawals name only their own pairing, and that a dial is
/// routed only by routing its pairing's keys produce (RAPP v26.12.29
/// §2.2.1, §4.3 and §4.5).
@Suite(.serialized)
internal final class StreamSessionDiscoveryTests {
  /// The two halves of one pairing, plus the requester half of another.
  private struct Pairing {
    let custodian: RappPairRecord
    let requester: RappPairRecord
  }

  /// A fixed instant inside one hint window.
  private static let instant = Date(timeIntervalSince1970: 1_800_000_000)
  private static let hintHexLength = 16
  private static let ephemeralNamePattern = "^refineid-[0-9a-f]{8}$"
  private static let instance = "refineid-7f2a1c84"

  private static func textRecord(_ fields: String...) -> Data {
    var bytes = Data()
    for field in fields {
      bytes.append(UInt8(field.utf8.count))
      bytes.append(contentsOf: field.utf8)
    }
    return bytes
  }

  private static func pairing() throws -> Pairing {
    let custodianKey = Curve25519.KeyAgreement.PrivateKey()
    let requesterKey = Curve25519.KeyAgreement.PrivateKey()
    return Pairing(
      custodian: try PairRecordFixture.makePairRecord(
        localStaticPrivate: custodianKey.rawRepresentation,
        localStaticPublic: custodianKey.publicKey.rawRepresentation,
        localRole: .proxy,
        remotePublicKey: requesterKey.publicKey.rawRepresentation),
      requester: try PairRecordFixture.makePairRecord(
        localStaticPrivate: requesterKey.rawRepresentation,
        localStaticPublic: requesterKey.publicKey.rawRepresentation,
        localRole: .requester,
        remotePublicKey: custodianKey.publicKey.rawRepresentation))
  }

  private static func candidate(_ record: RappPairRecord, at date: Date) throws
    -> RappAnnouncementCandidate
  {
    RappAnnouncementCandidate(
      hint: try record.discoveryHint(unixTimeSeconds: StreamRendezvousName.unixTime(date)),
      lastUsedMs: 0)
  }

  @Test
  internal func testEphemeralNamesAreRandom() {
    let first = StreamRendezvousName.ephemeralName()
    let second = StreamRendezvousName.ephemeralName()
    #expect((first.range(of: Self.ephemeralNamePattern, options: .regularExpression)) != nil)
    #expect((first) != (second))
  }

  @Test
  internal func testRawTextPreservesValuesAndRejectsDuplicateKeys() throws {
    let published = NWTXTRecord(StreamRendezvousName.pairingAttributes)
    #expect(
      StreamRendezvousName.Record(published.data)?.attributes
        == StreamRendezvousName.pairingAttributes)
    let repeatedStamp = NWTXTRecord(Self.textRecord("v=26.12.29", "mode=pairing", "v=26.12.29"))
    #expect(StreamRendezvousName.Record(repeatedStamp.data) == nil)
    let mixed = Self.textRecord("MoDe=Pairing", "V=26.12.29")
    let decoded = try #require(StreamRendezvousName.Record(mixed)).attributes
    #expect(decoded == ["mode": "Pairing", "v": "26.12.29"])
    #expect(StreamRendezvousName.pairingRecord(decoded) == nil)
    for mode in ["pairing", "session", "withdrawn"] {
      let base = Self.textRecord("mode=\(mode)", "v=26.12.29")
      for duplicate in ["v=26.12.29", "v=1", "V=26.12.29", "mode=\(mode)", "MoDe=session"] {
        let repeated = Self.textRecord(duplicate)
        #expect(StreamRendezvousName.Record(base + repeated) == nil)
        #expect(StreamRendezvousName.Record(repeated + base) == nil)
      }
    }
  }

  @Test
  internal func testRawTextRejectsMalformedFramingWithoutKeepingValidPrefix() {
    let base = Self.textRecord("mode=session", "v=26.12.29")
    #expect(StreamRendezvousName.Record(Data()) == nil)
    #expect(StreamRendezvousName.Record(base.dropLast()) == nil)
    for suffix in [
      Data([0]), Data([1]), Data([255, 0]), Self.textRecord("hints"), Self.textRecord("hints="),
      Self.textRecord("=value"), Self.textRecord("hints=\u{0}"), Data([3, 118, 61, 255]),
    ] {
      #expect(StreamRendezvousName.Record(base + suffix) == nil)
    }
  }

  @Test
  internal func testPairingAdvertisementRequiresExactStamp() {
    let attributes = StreamRendezvousName.pairingAttributes
    #expect(attributes == ["v": "26.12.29", "mode": "pairing"])
    #expect(StreamRendezvousName.pairingRecord(attributes) == .compatible)
    #expect(
      StreamRendezvousName.pairingRecord(["V": "26.12.29", "MODE": "pairing"]) == .compatible)
    for version in ["1", "26.12.28", "27.01.01"] {
      let other = ["v": version, "mode": "pairing"]
      #expect(StreamRendezvousName.pairingRecord(other) == .versionMismatch)
    }
    for malformed in [
      ["mode": "pairing"], ["v": "026.12.29", "mode": "pairing"],
      ["v": "26.12.29 ", "mode": "pairing"], ["v": "26.12.29", "mode": "session"],
      ["v": "26.12.29", "mode": "pairing", "V": "26.12.29"],
      ["v": "26.12.29", "mode": "pairing", "other": "value"],
    ] {
      #expect(StreamRendezvousName.pairingRecord(malformed) == nil)
    }
  }

  @Test
  internal func testStaleStampsCannotMatchValidHints() throws {
    let pair = try Self.pairing()
    var session = StreamRendezvousName.sessionRecord(
      candidates: [try Self.candidate(pair.custodian, at: Self.instant)])
    let hint = try pair.custodian.withdrawalHint(
      instance: Self.instance, unixTimeSeconds: StreamRendezvousName.unixTime(Self.instant))
    var withdrawal = StreamRendezvousName.withdrawnRecord(
      candidates: [RappAnnouncementCandidate(hint: hint, lastUsedMs: 0)])
    for version: String? in [nil, "1", "26.12.28", "026.12.29", "26.12.29 "] {
      session["v"] = version
      withdrawal["v"] = version
      #expect(!StreamRendezvousName.sessionRecord(session, holds: pair.requester, at: Self.instant))
      #expect(
        !StreamRendezvousName.withdrawnRecord(
          withdrawal, instance: Self.instance, withdraws: pair.requester, at: Self.instant))
    }
  }

  @Test
  internal func testSessionRecordCarriesOnlyHints() throws {
    let pair = try Self.pairing()
    let record = StreamRendezvousName.sessionRecord(
      candidates: [try Self.candidate(pair.custodian, at: Self.instant)])
    #expect(record["v"] == "26.12.29")
    #expect((record["mode"]) == ("session"))
    #expect((record["hints"]?.count) == (Self.hintHexLength))
    #expect((Set(record.keys)) == (["v", "mode", "hints"]))
  }

  @Test
  internal func testHintsNameOnlyTheirOwnPairingWithinAdjacentWindows() throws {
    let pair = try Self.pairing()
    let other = try Self.pairing()
    let window = TimeInterval(StreamRendezvousName.hintEpochSeconds)
    let record = StreamRendezvousName.sessionRecord(
      candidates: [try Self.candidate(pair.custodian, at: Self.instant)])
    #expect((StreamRendezvousName.sessionRecord(record, holds: pair.requester, at: Self.instant)))
    #expect(
      (StreamRendezvousName.sessionRecord(
        record, holds: pair.requester, at: Self.instant.addingTimeInterval(window))))
    #expect(
      !(StreamRendezvousName.sessionRecord(
        record, holds: pair.requester, at: Self.instant.addingTimeInterval(2 * window))))
    #expect(!(StreamRendezvousName.sessionRecord(record, holds: other.requester, at: Self.instant)))
    #expect(
      !(StreamRendezvousName.sessionRecord(
        StreamRendezvousName.pairingAttributes, holds: pair.requester, at: Self.instant)))
  }

  @Test
  internal func testAtMostFourHintsArePublished() throws {
    let candidates = try (0..<6).map { _ in
      try Self.candidate(Self.pairing().custodian, at: Self.instant)
    }
    let record = StreamRendezvousName.sessionRecord(candidates: candidates)
    #expect((record["hints"]?.split(separator: ",").count) == (4))
  }

  @Test
  internal func testFreshRoutingReachesOnlyItsPairingOnce() throws {
    let pair = try Self.pairing()
    let other = try Self.pairing()
    let profile = rappStreamProfileName()
    let router = RappSessionRouter()
    let records = [other.custodian, pair.custodian]
    let first = try pair.requester.sessionPreamble(transportProfile: profile)
    let second = try pair.requester.sessionPreamble(transportProfile: profile)
    #expect((first) != (second), "every dial draws fresh routing")
    #expect(
      (router.route(transportProfile: profile, preamble: first, records: records))
        == (.session(index: 1)))
    #expect(
      (router.route(transportProfile: profile, preamble: first, records: records)) == (.refuse),
      "a replayed preamble is refused")
    #expect(
      (router.route(transportProfile: profile, preamble: second, records: [other.custodian]))
        == (.refuse))
    #expect(
      (router.route(transportProfile: profile, preamble: Data("noise".utf8), records: records))
        == (.refuse))
    #expect(
      (router.route(
        transportProfile: profile,
        preamble: try rappPairingPreamble(transportProfile: profile), records: records))
        == (.pairing))
  }

  @Test
  internal func testWithdrawalNamesItsPairingOnItsInstanceOnly() throws {
    let pair = try Self.pairing()
    let other = try Self.pairing()
    let time = StreamRendezvousName.unixTime(Self.instant)
    let hint = try pair.custodian.withdrawalHint(instance: Self.instance, unixTimeSeconds: time)
    let record = StreamRendezvousName.withdrawnRecord(
      candidates: [RappAnnouncementCandidate(hint: hint, lastUsedMs: 0)])
    #expect(record["v"] == "26.12.29")
    #expect((record["withdrawn"]?.split(separator: ",").count) == (8))
    #expect(
      (StreamRendezvousName.withdrawnRecord(
        record, instance: Self.instance, withdraws: pair.requester, at: Self.instant)))
    #expect(
      !(StreamRendezvousName.withdrawnRecord(
        record, instance: "refineid-b3d90e15", withdraws: pair.requester, at: Self.instant)))
    #expect(
      !(StreamRendezvousName.withdrawnRecord(
        record, instance: Self.instance, withdraws: other.requester, at: Self.instant)))
  }
}
