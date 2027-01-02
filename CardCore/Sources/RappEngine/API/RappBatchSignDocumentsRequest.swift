// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The document names, key profile, algorithm, and digests chosen for a
/// remote batch document signature (RAPP v26.12.29 section 9.3).
public struct RappBatchSignDocumentsRequest: Equatable, Sendable {
  /// Document display names, paired by position with `digests`.
  public let documentNames: [String]
  /// The signature key's profile.
  public let keyProfile: RappCardKeyProfile
  /// The document signature scheme.
  public let algorithm: RappSignatureAlgorithm
  /// Document digests, paired by position with `documentNames`.
  public let digests: [Data]

  /// Groups the batch request parameters for admission by the operation bridge.
  public init(
    documentNames: [String],
    keyProfile: RappCardKeyProfile,
    algorithm: RappSignatureAlgorithm,
    digests: [Data]
  ) {
    self.documentNames = documentNames
    self.keyProfile = keyProfile
    self.algorithm = algorithm
    self.digests = digests
  }
}
