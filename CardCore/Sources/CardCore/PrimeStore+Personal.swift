// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

extension PrimeStore {
  /// Public evidence for one selected registration.
  ///
  /// It carries no access number and confers no authority to use a private key.
  public struct Registration: Equatable, Sendable {
    private let account: String
    internal let loginSerial: TokenInfoFile.SerialField?
    /// Exact registered chip serial.
    public let chip: ChipSerial
    /// The registered authentication leaf.
    public let certificate: Data
    /// Card profile observed at setup.
    public let numbering: CredentialReferenceSet
    /// Last observation of the signing credential.
    public let signingCheck: PrimedIdentity.SigningCheck?

    /// Non-identifying random generation of this selection.
    public var generation: UUID? {
      account.split(separator: ":").last.flatMap { UUID(uuidString: String($0)) }
    }

    /// Re-read the selected generation after every suspension.
    public var isCurrent: Bool { PrimeStore.registration == self }

    fileprivate init?(_ item: StoredItem) {
      guard let profile = item.identity.cardNumbering, profile != .organization else {
        return nil
      }
      account = item.account
      loginSerial = item.identity.loginSerial
      chip = item.identity.chipSerial
      certificate = item.identity.certDER
      numbering = profile
      signingCheck = item.identity.signingCheck
    }

    /// Persist only a restriction against the exact selected generation.
    ///
    /// An interrupted tap supplies no evidence. A stale completion cannot
    /// replace another registration or recreate a forgotten identity.
    @discardableResult
    public func restrictSigning(initialPin2: Bool) -> Bool {
      guard signingCheck == .onDemand, isCurrent, let item = PrimeStore.selectedItem(),
        item.account == account
      else { return false }
      let identity = item.identity
      guard
        var replacement = PrimedIdentity(
          can: identity.can, certificate: identity.certDER, issuer: identity.issuerDER,
          chipSerial: identity.chipSerial, activationCheck: identity.activationCheck,
          signingCheck: initialPin2 ? .initialPin2 : .unavailable,
          printedSerial: identity.printedSerial, cardNumbering: identity.cardNumbering)
      else { return false }
      replacement.loginSerial = identity.loginSerial
      guard let payload = try? JSONEncoder().encode(replacement) else { return false }
      #if DEBUG
        if TestCredentialEnvironment.isTestMode {
          guard TestCredentialEnvironment.readPrime(account: account) != nil else { return false }
          TestCredentialEnvironment.storePrime(payload, account: account)
          return true
        }
      #endif
      let values = [kSecValueData as String: payload]
      return SecItemUpdate(
        PrimeStore.query(account: account) as CFDictionary, values as CFDictionary
      ) == errSecSuccess
    }
  }

  /// The personal identity eligible for this phone's current selection.
  public static var selectedIdentity: PrimedIdentity? {
    guard let identity = selectedItem()?.identity else { return nil }
    if let issuer = identity.issuerDER {
      ChainMaterialCache.shared.register(issuer)
    }
    return identity
  }

  /// A snapshot of one personal card registration in protected storage.
  public static var registration: Registration? {
    selectedItem().flatMap(Registration.init)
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
