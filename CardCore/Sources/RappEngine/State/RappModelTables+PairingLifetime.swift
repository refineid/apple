// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

extension RappModelTables {
  /// Pairing component rules from a stored pairing's sessions to its end:
  /// forgetting and revocation (RAPP v26.11.8 §4.5, §4.6).
  internal static let pairingLifetime: [RappRule<PairingState, PairingEvent>] = [
    RappRule(
      from: .pairedDisconnected,
      event: .sessionHealthy,
      role: .both,
      destination: .pairedConnected,
      actions: [.showConnected]
    ),
    RappRule(
      from: .pairedConnected,
      event: .sessionClosed,
      role: .both,
      destination: .pairedDisconnected,
      actions: [.showPairedDisconnected]
    ),
    RappRule(
      from: .pairedConnected,
      event: .peerWithdrawalNotice,
      role: .custodian,
      destination: .pairedDisconnected,
      actions: [.showPeerWithdrawn]
    ),
    RappRule(
      from: .pairedConnected,
      event: .forgetPairing,
      role: .both,
      condition: .localUserAction,
      destination: .revoked,
      actions: [
        .sendClosePairingRevoked, .closeSession, .destroyPairKeys,
        .withdrawIdentity, .showForgotten,
      ]
    ),
    RappRule(
      from: .pairedDisconnected,
      event: .forgetPairing,
      role: .both,
      condition: .localUserAction,
      destination: .revoked,
      actions: [.destroyPairKeys, .withdrawIdentity, .showForgotten]
    ),
    RappRule(
      from: [.pairedDisconnected, .pairedConnected],
      event: .peerRevocationNotice,
      role: .both,
      destination: .revoked,
      actions: [
        .closeSession, .destroyPairKeys, .withdrawIdentity, .showPeerForgot,
      ]
    ),
    RappRule(
      from: .revoked,
      event: .forgetPairing,
      role: .both,
      condition: .localUserAction,
      destination: .unpaired,
      actions: [.clearResidualPairRecord]
    ),
  ]
}
