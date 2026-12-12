// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  /// Ending a pairing by destroying its record and keys immediately.
  ///
  /// With a session open the endpoint sends a best-effort `pairing_revoked`
  /// close and destroys the record immediately.
  public enum RappPairRevocation {
    /// Destroys `pair` and its key now.
    public static func revoke(
      _ pair: RappPairRecord, in vault: RappDeviceVault, clock: RappPlatformClock
    ) throws {
      try pair.revoke(vault: vault, revokedAtMs: clock.wallMilliseconds())
      try clearSelection(of: pair.metadata().pairId, in: vault)
    }

    /// Destroys the pairing `pairID` names, when the vault still holds it.
    ///
    /// A pairing the vault no longer holds is already gone; a record the
    /// vault holds but cannot read is destroyed all the same.
    public static func revoke(
      pairID: Data, in vault: RappDeviceVault, clock: RappPlatformClock
    ) throws {
      do {
        try revoke(
          try RappPairRecord.loadFromVault(pairId: pairID, vault: vault), in: vault, clock: clock)
      } catch RappBindingError.PairNotFound {
        return
      } catch RappBindingError.InvalidInput {
        try vault.revokePair(pairID: pairID, revokedAtMilliseconds: clock.wallMilliseconds())
        try clearSelection(of: pairID, in: vault)
      }
    }

    private static func clearSelection(of pairID: Data, in vault: RappDeviceVault) throws {
      if try vault.selectedPairID() == pairID {
        try vault.clearSelectedPair()
      }
    }
  }
#endif
