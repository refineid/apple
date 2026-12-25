// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

extension OperationBodyTests {
  private static func checkBody(
    _ body: [String: WireValue], _ name: String, _ corpus: OperationCorpus
  ) throws {
    let expected = try Self.expected(corpus, name)
    #expect(try WireValue.map(body).encoded().hex == expected, "\(name)")
  }

  @Test("Pairing introductions, grants and abort match the independent encodings")
  internal func pairingBodies() throws {
    let corpus = try Self.corpus()
    let inputs = corpus.fixedInputs
    let displayName = try #require(RappDisplayName(inputs.displayName))
    let profiles = try inputs.grantedProfiles.map { try profileName(.text($0)) }
    let offerHash = try Data(hex: inputs.offerHash)
    let custodian = PairingHello(
      parameters: NegotiatedParameters(
        offerHash: offerHash, transportProfile: StreamProfile.name,
        candidateIdentifier: TransportRegistry.streamCandidateIdentifier),
      displayName: displayName, platform: inputs.platform, requestedProfiles: nil)
    let requester = PairingHello(
      parameters: NegotiatedParameters(
        offerHash: offerHash, transportProfile: RappBleGattProfile.name,
        candidateIdentifier: RappBleGattProfile.candidateId),
      displayName: displayName, platform: inputs.platform, requestedProfiles: profiles)
    let confirm = PairingConfirm(grantedProfiles: profiles)
    try Self.checkBody(custodian.body(), "pairing-hello-custodian", corpus)
    try Self.checkBody(requester.body(), "pairing-hello-requester", corpus)
    try Self.checkBody(confirm.body(), "pairing-confirm", corpus)
    try Self.checkBody(["reason": .text(inputs.abortReason)], "pairing-abort", corpus)
  }

  @Test("Session introductions and liveness bodies match the independent encodings")
  internal func sessionBodies() throws {
    let corpus = try Self.corpus()
    let inputs = corpus.fixedInputs
    let displayName = try #require(RappDisplayName(inputs.displayName))
    let ready = SessionReady(
      parameters: SessionParameters(
        transportProfile: StreamProfile.name,
        candidateIdentifier: TransportRegistry.streamCandidateIdentifier,
        grantsHash: try Data(hex: inputs.grantsHash)),
      nonce: try Data(hex: inputs.sessionNonce), displayName: displayName)
    try Self.checkBody(ready.body(), "session-ready", corpus)
    try Self.checkBody(SessionHello(displayName: displayName).body(), "session-hello", corpus)
    let challenge = try #require(PingChallenge(try Data(hex: inputs.livenessChallenge)))
    for name in ["liveness-ping", "liveness-pong"] {
      try Self.checkBody(["challenge": .bytes(challenge.bytes)], name, corpus)
    }
  }
}
