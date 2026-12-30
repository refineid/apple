// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

extension PrimeStore {
  /// The dated marker naming the app's own registration field.
  private struct RegistrationFieldMark: Codable {
    let markedAt: Date
    let fieldID: UUID
    var approved = false

    var isFresh: Bool {
      let age = Date().timeIntervalSince(markedAt)
      return age >= -allowedFutureSkew && age <= maximumMarkAge
    }
  }

  /// Names the app's registration hold for the extension's mint.
  private static let registrationMarkAccount = "registration-field-mark"

  /// A mark exists only to bridge one registration hold.
  private static let maximumMarkAge: TimeInterval = 90

  /// Tolerates a small wall-clock adjustment between app and extension.
  private static let allowedFutureSkew: TimeInterval = 5

  /// Whether the app's registration hold is running right now, for a
  /// mint that publishes from a prime outside this store.
  public static var isRegistrationFieldMarked: Bool {
    registrationID != nil
  }

  /// A fresh field waits for the app to validate and store this insertion.
  public static var registrationID: UUID? { registrationMark()?.fieldID }

  /// Every decodable prime.
  internal static func storedItems() -> [StoredItem] {
    storedRecords().compactMap { record in
      record.identity.map { StoredItem(account: record.account, identity: $0) }
    }
  }

  /// Every prime record whose bytes could be read, decodable or not.
  internal static func storedRecords() -> [StoredRecord] {
    #if DEBUG
      if TestCredentialEnvironment.isTestMode {
        return TestCredentialEnvironment.allPrimes().map { account, data in
          StoredRecord(account: account, identity: identity(decoding: data))
        }
      }
    #endif
    var search: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
    ]
    if KeychainPlatform.usesDataProtection {
      search[kSecUseDataProtectionKeychain as String] = true
      search[kSecAttrSynchronizable as String] = false
      search[kSecReturnData as String] = true
    }
    search[kSecMatchLimit as String] = kSecMatchLimitAll
    search[kSecReturnAttributes as String] = true
    var items: CFTypeRef?
    guard SecItemCopyMatching(search as CFDictionary, &items) == errSecSuccess,
      let found = items as? [[String: Any]]
    else {
      return []
    }
    return found.compactMap { (attributes: [String: Any]) -> StoredRecord? in
      guard
        let account = attributes[kSecAttrAccount as String] as? String,
        account != registrationMarkAccount,
        let data = attributes[kSecValueData as String] as? Data ?? readData(account: account)
      else {
        return nil
      }
      return StoredRecord(account: account, identity: identity(decoding: data))
    }
  }

  /// Item coordinates shared by every operation on one card's prime.
  ///
  /// The accessibility attribute is deliberately absent here: it belongs
  /// on the write, and a search that filters on it would miss items
  /// written under any other policy instead of replacing them.
  internal static func query(account: String) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    if account == registrationMarkAccount {
      query[kSecAttrService as String] = service + ".field"
    }
    if KeychainPlatform.usesDataProtection {
      query[kSecUseDataProtectionKeychain as String] = true
      query[kSecAttrSynchronizable as String] = false
    }
    return query
  }

  /// Marks the next NFC field as the app's own registration hold.
  ///
  /// Written BEFORE the app opens its slot: `ctkd` asks the extension
  /// for a token the moment the card arrives, so anything written after
  /// that races the mint. While the mark is fresh the extension
  /// publishes metadata without taking a card session, leaving the card
  /// to the app for PACE, the reads, and `registerSmartCard`. Returns the
  /// keychain's own status.
  @discardableResult
  public static func markRegistrationField(_ fieldID: UUID) -> OSStatus {
    guard
      let payload = try? JSONEncoder().encode(
        RegistrationFieldMark(markedAt: Date(), fieldID: fieldID))
    else {
      return errSecParam
    }
    var attributes = registrationQuery(fieldID)
    attributes[kSecValueData as String] = payload
    if KeychainPlatform.usesDataProtection {
      attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    }
    let status = SecItemAdd(attributes as CFDictionary, nil)
    guard status == errSecDuplicateItem else { return status }
    guard let existing = try? storedMark() else { return errSecDecode }
    if existing.isFresh { return errSecDuplicateItem }
    let removed = SecItemDelete(registrationQuery(existing.fieldID) as CFDictionary)
    guard removed == errSecSuccess || removed == errSecItemNotFound else { return removed }
    return SecItemAdd(attributes as CFDictionary, nil)
  }

  /// Only at launch or during an explicit reset of all registrations.
  @discardableResult
  public static func clearRegistrationField() -> Bool {
    #if DEBUG
      if TestCredentialEnvironment.isTestMode { return true }
    #endif
    let status = SecItemDelete(query(account: registrationMarkAccount) as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }

  /// Approves only the registration that completed the live read.
  public static func approveRegistration(_ fieldID: UUID) -> Bool {
    guard var mark = registrationMark(), mark.fieldID == fieldID else { return false }
    mark.approved = true
    guard let data = try? JSONEncoder().encode(mark) else { return false }
    let change = [kSecValueData as String: data]
    return SecItemUpdate(registrationQuery(fieldID) as CFDictionary, change as CFDictionary)
      == errSecSuccess
  }

  /// A delayed mint never switches to signing when its registration ends.
  public static func registrationApproved(_ fieldID: UUID) -> Bool {
    guard let mark = registrationMark(), mark.fieldID == fieldID else { return false }
    return mark.approved
  }

  /// An unreadable owner cannot be mistaken for an idle antenna.
  public static func checkedRegistrationID() throws -> UUID? {
    guard let mark = try storedMark(), mark.isFresh else { return nil }
    return mark.fieldID
  }

  private static func registrationMark() -> RegistrationFieldMark? {
    guard let mark = try? storedMark(), mark.isFresh else { return nil }
    return mark
  }

  private static func storedMark() throws -> RegistrationFieldMark? {
    var search = query(account: registrationMarkAccount)
    search[kSecReturnData as String] = true
    var item: CFTypeRef?
    let result = SecItemCopyMatching(search as CFDictionary, &item)
    if result == errSecItemNotFound { return nil }
    guard result == errSecSuccess, let data = item as? Data else {
      throw CardOperationError.sessionUnavailable
    }
    return try JSONDecoder().decode(RegistrationFieldMark.self, from: data)
  }

  /// Never let a delayed approval or cleanup target a replacement hold.
  internal static func registrationQuery(_ fieldID: UUID) -> [String: Any] {
    var coordinates = query(account: registrationMarkAccount)
    coordinates[kSecAttrGeneric as String] = Data(fieldID.uuidString.utf8)
    return coordinates
  }

  /// Release only the registration created by this hold.
  public static func clearRegistrationField(matching fieldID: UUID) {
    SecItemDelete(registrationQuery(fieldID) as CFDictionary)
  }

  /// Removes one account without exposing its coordinates to callers.
  internal static func delete(account: String) {
    #if DEBUG
      if TestCredentialEnvironment.isTestMode {
        TestCredentialEnvironment.deletePrime(account: account)
        return
      }
    #endif
    SecItemDelete(query(account: account) as CFDictionary)
  }
}
