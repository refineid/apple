// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

extension PrimeStore {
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
    if KeychainPlatform.usesDataProtection {
      query[kSecUseDataProtectionKeychain as String] = true
      query[kSecAttrSynchronizable as String] = false
    }
    return query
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
