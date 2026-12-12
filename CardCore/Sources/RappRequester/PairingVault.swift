// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// The stored pairings a click off forgets, as the forgetting reads and
/// changes them.
///
/// The app's vault holds them in the keychain behind RAPP's own record
/// format; the forgetting needs only these three operations, so it can run
/// against a vault that keeps them anywhere.
public protocol PairingVault: Sendable {
  /// The pairings stored now.
  func activePairIDs() throws -> [Data]

  /// When the pairing `pairID` was made, in milliseconds since the Unix
  /// epoch.
  func createdAtMs(of pairID: Data) throws -> UInt64?

  /// Destroys the pairing `pairID` and its key.
  func destroy(_ pairID: Data) throws
}
