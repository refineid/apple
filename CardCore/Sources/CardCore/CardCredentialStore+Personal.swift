// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

extension CardCredentialStore {
  /// Only the account identifier, never the CAN, lives at this fixed address.
  internal static let selectionAccount = "personal-selection"
  internal static let personalPrefix = "personal-can-"

  internal static var selectedAccount: String? {
    guard let account = read(account: selectionAccount),
      account.hasPrefix(personalPrefix)
    else { return nil }
    return account
  }

  /// A machine-use lookup for card operations only.
  public static func accessNumberForOperation() -> String? {
    guard let account = selectedAccount, let digits = read(account: account),
      CardAccessNumber(digits: digits) != nil
    else { return nil }
    return digits
  }

  /// Stage each replacement under a new name, even for the same chip.
  internal static func freshAccount(for chip: ChipSerial) -> String {
    personalPrefix + PersonalCardAccessNumber.account(for: chip) + ":" + UUID().uuidString
  }

  /// Matching digits alone cannot select a card.
  public static func isSelected(_ identity: PrimedIdentity) -> Bool {
    let account = personalPrefix + PersonalCardAccessNumber.account(for: identity.chipSerial)
    guard let selected = selectedAccount, selected.hasPrefix(account + ":") else { return false }
    return read(account: selected) == identity.can
  }

  /// Only a live, chip-bound CAN can replace this device's selected credential.
  @discardableResult
  public static func save(
    cardAccessNumber verified: PersonalCardAccessNumber,
    identity: PrimedIdentity,
    forLookup lookupID: PrimeLookupIdentifier
  ) -> OSStatus {
    guard identity.chipSerial == verified.chip, identity.can == verified.number.storageValue
    else { return errSecParam }
    return PrimeStore.storeSelecting(identity, forLookup: lookupID) { account in
      save(verified, to: account)
    }
  }

  private static func save(_ verified: PersonalCardAccessNumber, to account: String) -> OSStatus {
    let previous = selectedAccount
    let saved = write(verified.number.storageValue, account: account)
    guard saved == errSecSuccess else { return saved }
    let selected = write(account, account: selectionAccount)
    guard selected == errSecSuccess else {
      delete(account: account)
      return selected
    }
    if let previous {
      delete(account: previous)
      PrimeStore.deleteRegistration(for: previous)
    }
    delete(account: cardAccessNumberAccount)
    return errSecSuccess
  }

  internal static func forgetSelectedNumber() {
    let selected = selectedAccount
    delete(account: selectionAccount)
    if let selected { delete(account: selected) }
    // Include generations left by an interrupted setup.
    for account in CardCanOffer.accounts(prefix: personalPrefix, suffix: "") {
      delete(account: account)
    }
    delete(account: cardAccessNumberAccount)
  }
}
