// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// One short-lived retap offer in the device-local shared Keychain.
///
/// The account identifies the antenna, issue time and unique submission.
/// Only the Keychain value holds the number.
public struct ReaderCanOffer: Sendable {
  private static let prefix = "refineid-reader-offer-"
  private static let metadataFieldCount = 2
  private static let lifetime: TimeInterval = 120

  private let account: String

  /// Makes a new offer for this antenna.
  public init(slotName: String) {
    self.init(slotName: slotName, issued: Date())
  }

  internal init(slotName: String, issued: Date) {
    self.account =
      Self.readerPrefix(slotName) + String(issued.timeIntervalSince1970)
      + ":" + UUID().uuidString
  }

  /// Retrieves a pending offer once, before consulting the remembered library.
  public static func candidates(slotName: String) -> [CardCanOffer.Candidate] {
    if let candidate = take(slotName: slotName, now: Date()) { return [candidate] }
    return CardCredentialStore.cardAccessNumberCandidates()
  }

  internal static func take(slotName: String, now: Date) -> CardCanOffer.Candidate? {
    let reader = readerPrefix(slotName)
    let accounts = CardCanOffer.accounts(prefix: reader, suffix: "")
    guard accounts.count == 1, let key = accounts.first else { return nil }
    let parts = key.dropFirst(reader.count).split(separator: ":")
    guard parts.count == metadataFieldCount, let issued = TimeInterval(parts[0]),
      UUID(uuidString: String(parts[1])) != nil,
      (0..<lifetime).contains(now.timeIntervalSince1970 - issued),
      let digits = CardCredentialStore.readShared(account: key),
      let number = CardAccessNumber(digits: digits)
    else {
      CardCredentialStore.deleteShared(account: key)
      return nil
    }
    // A concurrent withdrawal or another consumer may have won the race.
    guard CardCredentialStore.deleteShared(account: key) else { return nil }
    return CardCanOffer.Candidate(digits: digits, number: number)
  }

  internal static func withdrawAll() {
    for key in CardCanOffer.accounts(prefix: prefix, suffix: "") {
      CardCredentialStore.deleteShared(account: key)
    }
  }

  private static func readerPrefix(_ slotName: String) -> String {
    prefix + Data(slotName.utf8).base64EncodedString() + ":"
  }

  /// Replaces any older request on just this antenna.
  public func publish(digits: String) -> Bool {
    guard CardAccessNumber(digits: digits) != nil,
      let separator = account.firstIndex(of: ":")
    else { return false }
    let reader = String(account[...separator])
    for key in CardCanOffer.accounts(prefix: reader, suffix: "") {
      CardCredentialStore.deleteShared(account: key)
    }
    return CardCredentialStore.writeShared(digits, account: account) == errSecSuccess
  }

  /// A delayed withdrawal cannot remove a newer request.
  public func withdraw() {
    CardCredentialStore.deleteShared(account: account)
  }
}
