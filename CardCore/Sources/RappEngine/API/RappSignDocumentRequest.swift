// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The document metadata, key profile, algorithm, and digest chosen for a
/// remote document signature (RAPP v26.12.29 section 9.3).
public struct RappSignDocumentRequest: Equatable, Sendable {
  /// The document or package display name.
  public let documentName: String
  /// File names inside a package in container order, or empty for a single document.
  public let containedFiles: [String]
  /// The signature key's profile.
  public let keyProfile: RappCardKeyProfile
  /// The document signature scheme.
  public let algorithm: RappSignatureAlgorithm
  /// The digest presented for qualified signing.
  public let digest: Data

  /// Groups the request parameters for admission by the operation bridge.
  public init(
    documentName: String,
    containedFiles: [String],
    keyProfile: RappCardKeyProfile,
    algorithm: RappSignatureAlgorithm,
    digest: Data
  ) {
    self.documentName = documentName
    self.containedFiles = containedFiles
    self.keyProfile = keyProfile
    self.algorithm = algorithm
    self.digest = digest
  }
}
