// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The `read_identity` answer a requester received (RAPP v26.12.29 §9.1),
/// within the bounds its schema states: built only from a ``CardIdentity``,
/// whose initializer checked them, at least one certificate included.
public struct RappCardIdentity: Equatable, Sendable {
  /// The cardholder's name.
  public let holderName: String
  /// The card identifier.
  public let cardId: String
  /// `YYYY-MM-DD`.
  public let issuanceDate: String
  /// `YYYY-MM-DD`.
  public let expirationDate: String
  /// DER-encoded certificates, at least one.
  public let certificates: [Data]

  internal var engineIdentity: CardIdentity {
    do {
      return try CardIdentity(
        holderName: holderName, cardIdentifier: cardId, issuanceDate: issuanceDate,
        expirationDate: expirationDate, certificates: certificates, tokenDisplayName: nil)
    } catch {
      preconditionFailure("RappCardIdentity validated on initialization: \(error)")
    }
  }

  internal init(_ identity: CardIdentity) {
    holderName = identity.holderName
    cardId = identity.cardIdentifier
    issuanceDate = identity.issuanceDate
    expirationDate = identity.expirationDate
    certificates = identity.certificates
  }

  /// Validates and constructs an identity payload for `read_identity` (section 9.1).
  ///
  /// Both dates are `YYYY-MM-DD`; at least one DER certificate travels.
  public init(
    holderName: String,
    cardId: String,
    issuanceDate: String,
    expirationDate: String,
    certificates: [Data]
  ) throws {
    let identity: CardIdentity
    do {
      identity = try CardIdentity(
        holderName: holderName, cardIdentifier: cardId, issuanceDate: issuanceDate,
        expirationDate: expirationDate, certificates: certificates, tokenDisplayName: nil)
    } catch {
      throw RappBindingError.InvalidInput
    }
    self.init(identity)
  }
}
