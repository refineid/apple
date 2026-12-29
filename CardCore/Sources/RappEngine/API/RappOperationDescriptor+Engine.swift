// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Translations between the public vocabulary and the engine's own.
///
/// The public names are the ones callers already wrote against, so they are
/// kept even where the engine spells a value differently.
extension RappOperationDescriptor {
  /// Describes the operation and its consent evidence for the holder.
  internal init(_ operation: CardOperation) {
    switch operation {
    case .inspectCard, .readIdentity, .readCertificate:
      self.init(
        kind: RappOperationKind(operation), displayContext: nil, keyProfile: nil,
        algorithm: nil, digest: Data())

    case .readTravel(let request):
      self.init(
        kind: .readTravel, displayContext: nil, keyProfile: nil, algorithm: nil,
        digest: Data(), certificate: request.certificate)
      travel = request

    case .browserAuthenticate(let origin, let profile, let algorithm, let digest):
      self.init(
        kind: .browserAuthenticate, displayContext: origin,
        keyProfile: RappCardKeyProfile(profile),
        algorithm: RappSignatureAlgorithm(algorithm), digest: digest)

    case .webEidAuthenticate(let binding, let profile, let algorithm, let digest):
      self.init(
        kind: .webEidAuthenticate, displayContext: binding.origin,
        keyProfile: RappCardKeyProfile(profile),
        algorithm: RappSignatureAlgorithm(algorithm), digest: digest,
        certificate: binding.certificate)

    case .scsSign(let request):
      self.init(
        kind: .scsSign, displayContext: request.binding.origin, keyProfile: request.keyProfile,
        algorithm: request.algorithm, digest: request.digest,
        certificate: request.binding.authenticationFingerprint, scs: request.binding)

    case .signDocument(let document, let profile, let algorithm, let digest):
      self.init(
        kind: .signDocument, displayContext: document.name,
        keyProfile: RappCardKeyProfile(profile), algorithm: RappSignatureAlgorithm(algorithm),
        digest: digest, containedFiles: document.containedFiles?.names ?? [])

    case .batchSignDocuments(let names, let profile, let algorithm, let digests):
      self.init(
        kind: .batchSignDocuments, displayContext: nil,
        keyProfile: RappCardKeyProfile(profile), algorithm: RappSignatureAlgorithm(algorithm),
        digest: Data(), documentNames: names, digests: digests)
    }
  }
}
