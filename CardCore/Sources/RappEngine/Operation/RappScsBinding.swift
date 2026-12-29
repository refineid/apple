// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The SCS origin, card, key and evidence presented together for consent (RAPP section 9.5).
public struct RappScsBinding: Equatable, Sendable {
  /// The requested certificate and the grant required to use it.
  public enum Kind: String, Sendable {
    case authentication = "authentication"
    case signature = "signature"

    internal var profile: ProfileName {
      switch self {
      case .authentication:
        .authentication
      case .signature:
        .documentSigning
      }
    }
  }

  /// Evidence specific to one SCS operation.
  ///
  /// The custodian checks that an agreement identifies the successful
  /// begin on this session before asking for consent.
  public enum Form: Equatable, Sendable {
    case begin(serviceRequest: Data, signingInput: Data)
    case challenge(nonce: Data)
    case document
    case executeCMS(agreement: RappOperationIdentifier, documentDigest: Data)
    case executeChallenge(nonce: Data, agreement: RappOperationIdentifier)
    case executeDocument(agreement: RappOperationIdentifier)

    /// An execute names the earlier begin independently of its own operation ID.
    public var agreement: RappOperationIdentifier? {
      switch self {
      case .executeCMS(let identifier, _), .executeChallenge(_, let identifier),
        .executeDocument(let identifier):
        identifier
      case .challenge, .document, .begin:
        nil
      }
    }
  }

  /// Browser-validated HTTPS origin.
  public let origin: String
  /// Which card key signs.
  public let kind: Kind
  /// Authentication leaf identifying the card.
  public let authenticationFingerprint: RappCertificateFingerprint
  /// Leaf for the requested key.
  public let certificateFingerprint: RappCertificateFingerprint
  /// The SCS step and its evidence.
  public let form: Form

  /// Groups the binding for validation with its algorithm and digest at admission.
  public init(
    origin: String,
    kind: Kind,
    authenticationFingerprint: RappCertificateFingerprint,
    certificateFingerprint: RappCertificateFingerprint,
    form: Form
  ) {
    self.origin = origin
    self.kind = kind
    self.authenticationFingerprint = authenticationFingerprint
    self.certificateFingerprint = certificateFingerprint
    self.form = form
  }
}
