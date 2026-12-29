// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What the holder is being asked to allow.
///
/// Documents stay with the requester. SCS includes evidence for the custodian.
public struct RappOperationDescriptor: Equatable, Sendable {
  /// The consent fields and document binding for a travel request.
  public internal(set) var travel: RappTravelRequest?
  /// The SCS origin, card, key and evidence, if this is an SCS signature.
  public let scs: RappScsBinding?
  /// Which operation is being asked for.
  public var kind: RappOperationKind
  /// The origin or document name to show the holder.
  public var displayContext: String?
  /// The key the operation uses, when it uses one.
  public var keyProfile: RappCardKeyProfile?
  /// The signature algorithm, when the operation signs.
  public var algorithm: RappSignatureAlgorithm?
  /// The already-hashed value to be signed.
  public var digest: Data
  /// Required live authentication certificate for Web eID and SCS.
  public var certificate: RappCertificateFingerprint?
  /// A batch's document names, in signing order; empty otherwise.
  public var documentNames: [String]
  /// A batch's digests, paired with `documentNames`; empty otherwise.
  public var digests: [Data]
  /// A package's files, in container order, shown under its name (RAPP
  /// v26.12.29 §9.3, §11 item 1); empty for any other operation.
  public var containedFiles: [String]

  /// Describes one operation for the holder.
  public init(
    kind: RappOperationKind,
    displayContext: String?,
    keyProfile: RappCardKeyProfile?,
    algorithm: RappSignatureAlgorithm?,
    digest: Data,
    certificate: RappCertificateFingerprint? = nil,
    documentNames: [String] = [],
    digests: [Data] = [],
    containedFiles: [String] = [],
    scs: RappScsBinding? = nil
  ) {
    self.scs = scs
    self.kind = kind
    self.displayContext = displayContext
    self.keyProfile = keyProfile
    self.algorithm = algorithm
    self.digest = digest
    self.certificate = certificate
    self.documentNames = documentNames
    self.digests = digests
    self.containedFiles = containedFiles
  }
}
