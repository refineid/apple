// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// One short-lived retap offer held by the running app.
public struct ReaderCanOffer: Sendable {
  private static let prefix = "refineid-reader-pipe-"
  private static let metadataFieldCount = 2
  private static let lifetime: TimeInterval = 120

  private let pipe = ReaderOfferPipe()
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
      let digits = ReaderOfferPipe.take(account: key),
      let number = CardAccessNumber(digits: digits)
    else {
      discard(key)
      return nil
    }
    return CardCanOffer.Candidate(digits: digits, number: number)
  }

  internal static func withdrawAll() {
    for key in CardCanOffer.accounts(prefix: "refineid-reader-offer-", suffix: "") {
      CardCredentialStore.deleteShared(account: key)
    }
    for key in CardCanOffer.accounts(prefix: prefix, suffix: "") {
      discard(key)
    }
  }

  private static func readerPrefix(_ slotName: String) -> String {
    prefix + Data(slotName.utf8).base64EncodedString() + ":"
  }

  internal static func storeKey(_ secret: String, account: String) -> Bool {
    CardCredentialStore.writeShared(secret, account: account) == errSecSuccess
  }

  private static func discard(_ key: String) {
    if CardCredentialStore.deleteShared(account: key) {
      ReaderOfferPipe.remove(account: key)
    }
  }

  /// Replaces any older request on just this antenna.
  public func publish(digits: String) -> Bool {
    guard let number = CardAccessNumber(digits: digits),
      let separator = account.firstIndex(of: ":")
    else { return false }
    let reader = String(account[...separator])
    for key in CardCanOffer.accounts(prefix: reader, suffix: "") {
      Self.discard(key)
    }
    return pipe.publish(number, account: account)
  }

  /// A delayed withdrawal cannot remove a newer request.
  public func withdraw() {
    pipe.close()
    Self.discard(account)
  }
}
