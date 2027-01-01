// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The identity fields a custodian returns for `read_identity`
/// (RAPP v26.12.29 §9.1).
public struct RappIdentityFields: Equatable, Sendable {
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

  /// Creates an identity answer from the fields the card read returned.
  public init(
    holderName: String,
    cardId: String,
    issuanceDate: String,
    expirationDate: String,
    certificates: [Data]
  ) {
    self.holderName = holderName
    self.cardId = cardId
    self.issuanceDate = issuanceDate
    self.expirationDate = expirationDate
    self.certificates = certificates
  }
}
