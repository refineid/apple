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

  /// Matching digits alone cannot select a card.
  public static func isSelected(_ identity: PrimedIdentity) -> Bool {
    let account = personalPrefix + PersonalCardAccessNumber.account(for: identity.chipSerial)
    return selectedAccount == account && read(account: account) == identity.can
  }

  /// Only a live, chip-bound CAN can replace this device's selected credential.
  @discardableResult
  public static func save(cardAccessNumber verified: PersonalCardAccessNumber) -> OSStatus {
    let account = personalPrefix + PersonalCardAccessNumber.account(for: verified.chip)
    let previous = selectedAccount
    let saved = write(verified.number.storageValue, account: account)
    guard saved == errSecSuccess else { return saved }
    if previous != account {
      let selected = write(account, account: selectionAccount)
      guard selected == errSecSuccess else {
        delete(account: account)
        return selected
      }
      if let previous { delete(account: previous) }
    }
    delete(account: cardAccessNumberAccount)
    return errSecSuccess
  }

  internal static func forgetSelectedNumber() {
    if let account = selectedAccount { delete(account: account) }
    delete(account: selectionAccount)
    delete(account: cardAccessNumberAccount)
  }
}
