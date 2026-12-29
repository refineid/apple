// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG
  import CryptoKit
  import Foundation

  extension RappOperationBridge {
    /// Fresh, process-only peers for the virtual reader.
    ///
    /// The pairing never leaves this factory. The peers authenticate and seal every frame.
    package static func virtualPeers(nowMs: UInt64) throws -> (
      requester: RappOperationBridge, custodian: RappOperationBridge
    ) {
      guard let tablet = RappDisplayName("Virtual tablet"),
        let phone = RappDisplayName("Virtual phone"),
        let nonce = rappRandomBytes(FlowLimit.readyNonce)
      else { throw RappBindingError.LocalStateFailure }
      let (client, server) = try virtualHandshake(tablet: tablet, phone: phone)
      let ready = try server.sendReady(nonce: nonce, displayName: phone)
      try server.enterEstablished()
      guard
        case .verified(phone, let hello) = try client.receiveReady(
          bytes: ready, displayName: tablet)
      else { throw RappBindingError.ProtocolFailure }
      try client.enterEstablished()
      let maximum = OperationRequest.defaultLifetimeMilliseconds
      let requester = try beginRequester(session: client, maximumLifetimeMs: maximum, nowMs: nowMs)
      let custodian = try beginProxy(session: server, maximumLifetimeMs: maximum, nowMs: nowMs)
      guard custodian.receiveFrame(bytes: hello, nowMs: nowMs) == .peerNamed(tablet) else {
        throw RappBindingError.ProtocolFailure
      }
      return (requester, custodian)
    }

    private static func virtualHandshake(tablet: RappDisplayName, phone: RappDisplayName) throws
      -> (RappSessionBridge, RappSessionBridge)
    {
      let clientKey = Curve25519.KeyAgreement.PrivateKey()
      let serverKey = Curve25519.KeyAgreement.PrivateKey()
      guard let identifier = rappRandomBytes(PairRecordSize.pairIdentifier) else {
        throw RappBindingError.LocalStateFailure
      }
      let profiles: [ProfileName] = [.cardStatus, .authentication, .documentSigning]
      func record(_ role: EndpointRole) throws -> RappPairRecord {
        let local = role == .requester ? clientKey : serverKey
        let peer = role == .requester ? serverKey : clientKey
        let pairing = try PairRecord(
          pairIdentifier: identifier, role: role,
          localStaticPrivate: local.rawRepresentation,
          localStaticPublic: local.publicKey.rawRepresentation,
          remoteStaticPublic: peer.publicKey.rawRepresentation,
          grantsHash: RappHashes.grantsHash(profiles: profiles.map(\.rawValue)), profiles: profiles,
          transport: PairTransportBinding(
            profile: StreamProfile.name,
            candidateIdentifier: TransportRegistry.streamCandidateIdentifier),
          createdAtMilliseconds: .zero,
          peerDisplayName: role == .requester ? phone.text : tablet.text, storageConfirmed: true)
        return RappPairRecord(record: pairing)
      }
      let client = try RappSessionBridge.beginRequester(
        pair: record(.requester), transportProfile: StreamProfile.name)
      let server = try RappSessionBridge.beginProxy(
        pair: record(.proxy), transportProfile: StreamProfile.name)
      try server.readHandshakeFrame(bytes: client.writeHandshakeFrame())
      try client.readHandshakeFrame(bytes: server.writeHandshakeFrame())
      try client.enterAuthentication()
      try server.enterAuthentication()
      return (client, server)
    }
  }
#endif
