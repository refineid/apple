// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A setup request carried by an empty reader token for exactly one insertion.
///
/// CryptoTokenKit supplies the slot and retires the token on departure.
/// The random instance distinguishes consecutive mints even for identical ATRs.
public struct ScopedDriverAsk: Equatable, Sendable {
  internal static let prefix = "reader-setup-"

  /// Reader slot reported by the token watcher.
  public let slotName: String
  /// A fresh value issued with this empty token.
  public let insertionID: UUID
  /// Setup action requested by this card.
  public let ask: CardDriverAsk

  /// Encodes only the action and a transient identifier.
  public var instanceID: String {
    Self.prefix + ask.rawValue + "-" + insertionID.uuidString
  }

  /// Makes a new event for a card in the local reader.
  public init(slotName: String, ask: CardDriverAsk) {
    self.slotName = slotName
    self.insertionID = UUID()
    self.ask = ask
  }

  /// Resolves an event using the live slot association provided by CryptoTokenKit.
  public init?(tokenID: String, slotName: String?) {
    guard let slotName, !slotName.isEmpty,
      tokenID.hasPrefix(CardTokenNamespace.tokenPrefix + Self.prefix)
    else { return nil }
    let body = tokenID.dropFirst((CardTokenNamespace.tokenPrefix + Self.prefix).count)
    guard let separator = body.firstIndex(of: "-"),
      let action = CardDriverAsk(rawValue: String(body[..<separator])),
      let nonce = UUID(uuidString: String(body[body.index(after: separator)...]))
    else { return nil }
    self.slotName = slotName
    self.insertionID = nonce
    self.ask = action
    guard CardTokenNamespace.tokenPrefix + instanceID == tokenID else { return nil }
  }

}
