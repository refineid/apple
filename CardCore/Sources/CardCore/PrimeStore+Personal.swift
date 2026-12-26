// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Security

extension PrimeStore {
  /// The personal identity eligible for this phone's current selection.
  public static var selectedIdentity: PrimedIdentity? {
    guard let identity = selectedItem()?.identity else { return nil }
    if let issuer = identity.issuerDER {
      ChainMaterialCache.shared.register(issuer)
    }
    return identity
  }

  /// An ATR identifies a family, so also require the selected chip and generation.
  public static func selectedContactless(lookupID: PrimeLookupIdentifier) -> ContactlessMatch? {
    guard let account = CardCredentialStore.selectedAccount,
      let identity = read(account: lookupID.value + ":" + account),
      CardCredentialStore.isSelected(identity),
      account == CardCredentialStore.selectedAccount
    else { return nil }
    return ContactlessMatch(identity: identity, isRegistrationField: isRegistrationFieldMarked)
  }

  internal static func selectedItem() -> StoredItem? {
    guard let account = CardCredentialStore.selectedAccount,
      let item = storedItems().first(where: { $0.account.hasSuffix(":" + account) }),
      CardCredentialStore.isSelected(item.identity),
      account == CardCredentialStore.selectedAccount
    else { return nil }
    return item
  }

  internal static func deleteRegistration(for account: String) {
    for record in storedRecords() where record.account.hasSuffix(":" + account) {
      delete(account: record.account)
    }
  }

  @discardableResult
  internal static func store(
    _ identity: PrimedIdentity, forLookup lookupID: PrimeLookupIdentifier
  ) -> OSStatus {
    store(identity, account: lookupID.value, insertOnly: false)
  }

  /// Keep the previous generation usable until the selection write succeeds.
  internal static func storeSelecting(
    _ identity: PrimedIdentity,
    forLookup lookupID: PrimeLookupIdentifier,
    select: (String) -> OSStatus
  ) -> OSStatus {
    let account = CardCredentialStore.freshAccount(for: identity.chipSerial)
    let staged = lookupID.value + ":" + account
    let written = store(identity, account: staged, insertOnly: true)
    guard written == errSecSuccess else { return written }
    let status = select(account)
    if status != errSecSuccess {
      delete(account: staged)
    } else {
      // Remove the old ATR-only record after the selection has committed.
      delete(account: lookupID.value)
    }
    return status
  }
}
