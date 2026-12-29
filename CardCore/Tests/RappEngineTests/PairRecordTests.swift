// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

@Suite("RAPP pair record storage format")
internal struct PairRecordTests {
  /// A record encoded with the field named replaced by the given value, so a
  /// rejection is driven from a record that is otherwise valid.
  private func mutated(
    _ encoded: Data, _ field: String, _ value: WireValue?
  ) throws -> Data {
    guard case .map(var map) = try decodeDeterministicCbor(encoded) else {
      throw PairRecordError.invalidInput
    }
    if let value {
      map[field] = value
    } else {
      map.removeValue(forKey: field)
    }
    return try WireValue.map(map).encoded()
  }

  @Test("The record stores exactly its fields under their storage keys")
  internal func encodingMatchesTheStoredForm() throws {
    #expect(try makePairRecord().encoded() == (try expectedPairRecordValue().encoded()))
  }

  @Test("A decode round trip preserves every field")
  internal func decodeRoundTripPreservesEveryField() throws {
    let record = try makePairRecord()
    #expect(try PairRecord.decode(try record.encoded()) == record)
  }

  @Test("An unknown key is rejected")
  internal func unknownKeyIsRejected() throws {
    let encoded = try makePairRecord().encoded()
    #expect(throws: (any Error).self) {
      _ = try PairRecord.decode(try mutated(encoded, "unexpected", .unsigned(1)))
    }
  }

  @Test("A missing key is rejected")
  internal func missingKeyIsRejected() throws {
    let encoded = try makePairRecord().encoded()
    #expect(throws: (any Error).self) {
      _ = try PairRecord.decode(try mutated(encoded, "grants_hash", nil))
    }
  }

  @Test("Saved pairings must carry the exact RAPP wire stamp")
  internal func wrongFormatVersionIsRejected() throws {
    let encoded = try makePairRecord().encoded()
    let stamp = RappNoise.wireVersion
    let earlier: WireValue = .array([.unsigned(26), .unsigned(12), .unsigned(12)])
    let future: WireValue = .array([
      .unsigned(stamp.year), .unsigned(stamp.month), .unsigned(stamp.day + 1),
    ])
    for stored: WireValue? in [nil, .unsigned(stamp.day), .text(stamp.bonjour), earlier, future] {
      #expect(throws: (any Error).self) {
        _ = try PairRecord.decode(try mutated(encoded, "format_version", stored))
      }
    }
  }

  @Test("An unregistered role is rejected")
  internal func unregisteredRoleIsRejected() throws {
    let encoded = try makePairRecord().encoded()
    #expect(throws: (any Error).self) {
      _ = try PairRecord.decode(try mutated(encoded, "role", .text("observer")))
    }
  }

  @Test("An unregistered profile is rejected")
  internal func unregisteredProfileIsRejected() throws {
    let encoded = try makePairRecord().encoded()
    #expect(throws: (any Error).self) {
      _ = try PairRecord.decode(
        try mutated(encoded, "profiles", .array([.text("fi.refineid.unknown")])))
    }
  }

  @Test("A new name replaces the peer's name in the record")
  internal func renamed() throws {
    let record = try makePairRecord()
    let renamed = record.renamed(DisplayNameFixture.requester)
    #expect(renamed.peerDisplayName == DisplayNameFixture.requester.text)
    #expect(try PairRecord.decode(try renamed.encoded()) == renamed)
  }

  @Test("Trailing bytes are rejected")
  internal func trailingBytesAreRejected() throws {
    let encoded = try makePairRecord().encoded()
    #expect(throws: (any Error).self) { _ = try PairRecord.decode(encoded + Data([0x00])) }
  }

  @Test("An all-zero static key is rejected")
  internal func allZeroStaticKeyIsRejected() {
    #expect(throws: (any Error).self) {
      _ = try PairRecord(
        pairIdentifier: filler(0x11, PairRecordSize.pairIdentifier),
        role: .proxy,
        localStaticPrivate: filler(0x00, PairRecordSize.staticKey),
        localStaticPublic: filler(0x44, PairRecordSize.staticKey),
        remoteStaticPublic: filler(0x55, PairRecordSize.staticKey),
        grantsHash: filler(0x66, PairRecordSize.grantsHash),
        profiles: [.cardStatus],
        transport: PairTransportBinding(profile: "p", candidateIdentifier: "c"),
        createdAtMilliseconds: 0,
        peerDisplayName: fixturePeerDisplayName,
        storageConfirmed: true)
    }
  }

  @Test("An empty profile set is rejected")
  internal func emptyProfileSetIsRejected() {
    #expect(throws: (any Error).self) {
      _ = try PairRecord(
        pairIdentifier: filler(0x11, PairRecordSize.pairIdentifier),
        role: .proxy,
        localStaticPrivate: filler(0x33, PairRecordSize.staticKey),
        localStaticPublic: filler(0x44, PairRecordSize.staticKey),
        remoteStaticPublic: filler(0x55, PairRecordSize.staticKey),
        grantsHash: filler(0x66, PairRecordSize.grantsHash),
        profiles: [],
        transport: PairTransportBinding(profile: "p", candidateIdentifier: "c"),
        createdAtMilliseconds: 0,
        peerDisplayName: fixturePeerDisplayName,
        storageConfirmed: true)
    }
  }

  @Test("A blank peer name is rejected, so no stored pairing is nameless")
  internal func blankPeerNameIsRejected() {
    #expect(throws: (any Error).self) {
      _ = try PairRecord(
        pairIdentifier: filler(0x11, PairRecordSize.pairIdentifier),
        role: .proxy,
        localStaticPrivate: filler(0x33, PairRecordSize.staticKey),
        localStaticPublic: filler(0x44, PairRecordSize.staticKey),
        remoteStaticPublic: filler(0x55, PairRecordSize.staticKey),
        grantsHash: filler(0x66, PairRecordSize.grantsHash),
        profiles: [.cardStatus],
        transport: PairTransportBinding(profile: "p", candidateIdentifier: "c"),
        createdAtMilliseconds: 0,
        peerDisplayName: " \n",
        storageConfirmed: true)
    }
  }

  @Test("A stored record without a peer name does not decode")
  internal func recordWithoutPeerNameDoesNotDecode() throws {
    guard case .map(var map) = expectedPairRecordValue() else {
      Issue.record("the fixture is a map")
      return
    }
    map.removeValue(forKey: "peer_display_name")
    let bytes = try WireValue.map(map).encoded()
    #expect(throws: (any Error).self) { _ = try PairRecord.decode(bytes) }
  }
}
