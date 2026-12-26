// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Security

extension PrimeStore {
  /// The personal identity eligible for this phone's current selection.
  public static var selectedIdentity: PrimedIdentity? {
    storedIdentities().first(where: CardCredentialStore.isSelected)
  }

  /// An ATR identifies a family, so also require the selected chip.
  public static func selectedContactless(lookupID: PrimeLookupIdentifier) -> ContactlessMatch? {
    guard let match = readContactless(lookupID: lookupID),
      CardCredentialStore.isSelected(match.identity)
    else { return nil }
    return match
  }

  /// Stages the record before switching the selected credential.
  ///
  /// The token driver waits for registration approval. Until both writes
  /// succeed, a record for another chip cannot match the selected account.
  public static func store(
    _ identity: PrimedIdentity,
    forLookup lookupID: PrimeLookupIdentifier,
    verified: PersonalCardAccessNumber
  ) -> OSStatus {
    guard identity.chipSerial == verified.chip, identity.can == verified.number.storageValue
    else { return errSecParam }
    return storeSelecting(identity, forLookup: lookupID) {
      CardCredentialStore.save(cardAccessNumber: verified)
    }
  }

  @discardableResult
  internal static func store(
    _ identity: PrimedIdentity, forLookup lookupID: PrimeLookupIdentifier
  ) -> OSStatus {
    store(identity, forLookup: lookupID, insertOnly: false)
  }

  internal static func storeSelecting(
    _ identity: PrimedIdentity,
    forLookup lookupID: PrimeLookupIdentifier,
    select: () -> OSStatus
  ) -> OSStatus {
    let previous = read(lookupID: lookupID)
    let written = store(identity, forLookup: lookupID, insertOnly: previous == nil)
    guard written == errSecSuccess else { return written }
    let status = select()
    if status != errSecSuccess {
      if let previous {
        let restored = store(previous, forLookup: lookupID)
        guard restored == errSecSuccess else { return restored }
      } else {
        forget(lookupID: lookupID)
      }
    }
    return status
  }
}
