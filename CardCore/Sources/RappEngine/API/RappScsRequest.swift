// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One SCS signature, including the evidence needed to authorize its digest.
public struct RappScsRequest: Equatable, Sendable {
  /// The origin, card, certificate and SCS step.
  public let binding: RappScsBinding
  /// The selected key's profile.
  public let keyProfile: RappCardKeyProfile
  /// The requested signature scheme.
  public let algorithm: RappSignatureAlgorithm
  /// The digest submitted for signature.
  public let digest: Data

  /// Groups the request parameters for admission by the operation bridge.
  public init(
    binding: RappScsBinding,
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
