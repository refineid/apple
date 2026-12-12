// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import CryptoKit
import Foundation
import Security

extension ChainMaterialCache {
  /// Query template for matching legacy persistent CA certificate items
  /// left in Keychain by earlier versions of the app.
  internal static func baseSearchQuery() -> [String: Any] {
    var search: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrSynchronizable as String: false,
    ]
    if let group = CardCredentialStore.sharedKeychainGroup {
      search[kSecAttrAccessGroup as String] = group
      search[kSecUseDataProtectionKeychain as String] = true
    } else if KeychainPlatform.usesDataProtection {
      search[kSecUseDataProtectionKeychain as String] = true
    }
    return search
  }

  /// Verifies that certificate bytes are within their validity window and
  /// assert certificate authority status.
  internal static func meetsPersistencePolicy(_ der: Data) -> Bool {
    guard let window = CertificateValidity.window(inDer: der) else {
      return false
    }
    let now = Date()
    guard window.notBefore <= now, now < window.notAfter else {
      return false
    }
    return CertificateFacts(der: der)?.isCertificateAuthority == true
  }

  /// Whether a certificate parses and its validity has not ended.
  internal static func isUnexpired(_ der: Data, at now: Date) -> Bool {
    guard let window = CertificateValidity.window(inDer: der) else { return false }
    return now < window.notAfter
  }

  /// The legacy keychain account one certificate was stored under: its
  /// SHA-256 fingerprint in lowercase hexadecimal.
  internal static func account(for der: Data) -> String {
    Data(SHA256.hash(data: der)).map { String(format: "%02x", $0) }.joined()
  }

  /// Purges any legacy persistent CA items from Keychain or the test store.
  ///
  /// On-card CA certificates are strictly in-memory and never persisted.
  internal static func deletePersistentCas() {
    #if DEBUG
      if TestCredentialEnvironment.isTestMode {
        TestCredentialEnvironment.forgetAllTrustedCas()
        return
      }
    #endif
    let deleteQuery = baseSearchQuery()
    _ = SecItemDelete(deleteQuery as CFDictionary)
  }
}
