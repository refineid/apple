// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// One durable pairing, as stored on this device only.
internal struct PairRecord: Equatable {
  /// Every key a stored record may carry, and must carry in full.
  private static let expectedKeys = [
    "format_version", "pair_id", "role", "local_static_private",
    "local_static_public", "remote_static_public", "grants_hash", "profiles", "transport_profile",
    "candidate_id", "transport_parameters", "created_at_ms", "storage_confirmed",
    "peer_display_name",
  ]

  internal let pairIdentifier: Data
  internal let role: EndpointRole
  internal let localStaticPrivate: Data
  internal let localStaticPublic: Data
  internal let remoteStaticPublic: Data
  internal let grantsHash: Data
  internal let profiles: [ProfileName]
  internal let transport: PairTransportBinding
  internal let createdAtMilliseconds: UInt64
  /// The name the peer gave in its `pairing.hello` (RAPP v26.11.8 §4.3
  /// item 3), kept with the keys so a stored pairing always names its peer,
  /// and replaced by the name its next sessions carry (§4.3 item 4).
  internal private(set) var peerDisplayName: String
  /// Whether both endpoints confirmed storing the pairing.
  ///
  /// A record stored before the peer's `pairing.stored` is unconfirmed
  /// (RAPP v26.11.8 §4.3 item 4): it opens no session, routes nothing,
  /// and is revoked when found at start-up.
  internal private(set) var storageConfirmed: Bool

  internal init(
    pairIdentifier: Data,
    role: EndpointRole,
    localStaticPrivate: Data,
    localStaticPublic: Data,
    remoteStaticPublic: Data,
    grantsHash: Data,
    profiles: [ProfileName],
    transport: PairTransportBinding,
    createdAtMilliseconds: UInt64,
    peerDisplayName: String,
    storageConfirmed: Bool
  ) throws {
    guard pairIdentifier.count == PairRecordSize.pairIdentifier,
      grantsHash.count == PairRecordSize.grantsHash,
      localStaticPrivate.count == PairRecordSize.staticKey,
      localStaticPublic.count == PairRecordSize.staticKey,
      remoteStaticPublic.count == PairRecordSize.staticKey
    else { throw PairRecordError.invalidInput }
    guard !localStaticPrivate.allSatisfy({ $0 == 0 }),
      !localStaticPublic.allSatisfy({ $0 == 0 }),
      !remoteStaticPublic.allSatisfy({ $0 == 0 })
    else { throw PairRecordError.invalidInput }
    guard !profiles.isEmpty else { throw PairRecordError.invalidInput }
    guard RappDisplayName.isLabel(peerDisplayName) else { throw PairRecordError.invalidInput }
    guard !transport.profile.isEmpty, !transport.candidateIdentifier.isEmpty else {
      throw PairRecordError.invalidInput
    }
    self.pairIdentifier = pairIdentifier
    self.role = role
    self.localStaticPrivate = localStaticPrivate
    self.localStaticPublic = localStaticPublic
    self.remoteStaticPublic = remoteStaticPublic
    self.grantsHash = grantsHash
    self.profiles = profiles
    self.transport = transport
    self.createdAtMilliseconds = createdAtMilliseconds
    self.peerDisplayName = peerDisplayName
    self.storageConfirmed = storageConfirmed
  }

  internal static func decode(_ bytes: Data) throws -> Self {
    guard let decoded = try? decodeDeterministicCbor(bytes),
      case .map(var map) = decoded
    else { throw PairRecordError.invalidInput }
    guard map.keys.allSatisfy(expectedKeys.contains) else { throw PairRecordError.invalidInput }
    guard map.removeValue(forKey: "format_version") == PairRecordFormat.current.value else {
      throw PairRecordError.invalidInput
    }
    let decodedPairIdentifier = try takeBytes(&map, "pair_id")
    guard let decodedRole = EndpointRole(rawValue: try takeText(&map, "role")) else {
      throw PairRecordError.invalidInput
    }
    let decodedLocalStaticPrivate = try takeBytes(&map, "local_static_private")
    let decodedLocalStaticPublic = try takeBytes(&map, "local_static_public")
    let decodedRemoteStaticPublic = try takeBytes(&map, "remote_static_public")
    let decodedGrantsHash = try takeBytes(&map, "grants_hash")
    let decodedProfiles = try takeTextArray(&map, "profiles").map { name -> ProfileName in
      guard let profile = ProfileName(rawValue: name) else { throw PairRecordError.invalidInput }
      return profile
    }
    let decodedTransport = PairTransportBinding(
      profile: try takeText(&map, "transport_profile"),
      candidateIdentifier: try takeText(&map, "candidate_id"),
      parameters: try takeMap(&map, "transport_parameters")
    )
    let decodedCreatedAtMilliseconds = try takeUnsigned(&map, "created_at_ms")
    let decodedStorageConfirmed = try takeBoolean(&map, "storage_confirmed")
    let decodedPeerDisplayName = try takeText(&map, "peer_display_name")
    guard map.isEmpty else { throw PairRecordError.invalidInput }
    return try Self(
      pairIdentifier: decodedPairIdentifier,
      role: decodedRole,
      localStaticPrivate: decodedLocalStaticPrivate,
      localStaticPublic: decodedLocalStaticPublic,
      remoteStaticPublic: decodedRemoteStaticPublic,
      grantsHash: decodedGrantsHash,
      profiles: decodedProfiles,
      transport: decodedTransport,
      createdAtMilliseconds: decodedCreatedAtMilliseconds,
      peerDisplayName: decodedPeerDisplayName,
      storageConfirmed: decodedStorageConfirmed
    )
  }

  /// This record naming its peer `name`, the name the peer's latest session
  /// carried (§4.3 item 4).
  internal func renamed(_ name: RappDisplayName) -> Self {
    var record = self
    record.peerDisplayName = name.text
    return record
  }

  internal func encoded() throws -> Data {
    let value = WireValue.map([
      "format_version": PairRecordFormat.current.value,
      "pair_id": .bytes(pairIdentifier),
      "role": .text(role.rawValue),
      "local_static_private": .bytes(localStaticPrivate),
      "local_static_public": .bytes(localStaticPublic),
      "remote_static_public": .bytes(remoteStaticPublic),
      "grants_hash": .bytes(grantsHash),
      "profiles": .array(profiles.map { .text($0.rawValue) }),
      "transport_profile": .text(transport.profile),
      "candidate_id": .text(transport.candidateIdentifier),
      "transport_parameters": .map(transport.parameters),
      "created_at_ms": .unsigned(createdAtMilliseconds),
      "storage_confirmed": .boolean(storageConfirmed),
      "peer_display_name": .text(peerDisplayName),
    ])
    do {
      return try value.encoded()
    } catch {
      throw PairRecordError.invalidInput
    }
  }

  /// This record in its confirmed form, once the peer's `pairing.stored`
  /// has arrived.
  internal func confirmed() -> Self {
    var record = self
    record.storageConfirmed = true
    return record
  }
}
