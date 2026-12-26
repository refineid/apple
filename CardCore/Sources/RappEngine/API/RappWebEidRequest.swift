// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The signed input and authentication key chosen for a Web eID login.
public struct RappWebEidRequest: Equatable, Sendable {
  /// The HTTPS site, nonce hash and authentication certificate.
  public let binding: RappWebEidBinding
  /// The authentication key's profile.
  public let keyProfile: RappCardKeyProfile
  /// The Web eID signature scheme.
  public let algorithm: RappSignatureAlgorithm
  /// The digest checked against the binding at admission.
  public let digest: Data

  /// Groups the request parameters for admission by the operation bridge.
  public init(
    binding: RappWebEidBinding,
    keyProfile: RappCardKeyProfile,
    algorithm: RappSignatureAlgorithm,
    digest: Data
  ) {
    self.binding = binding
    self.keyProfile = keyProfile
    self.algorithm = algorithm
    self.digest = digest
  }
}
