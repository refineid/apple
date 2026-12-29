// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if canImport(RappEngine)
  import Foundation
  import RappEngine

  /// A card operation the requester asks the paired proxy to perform.
  public enum RappRequesterOperation: Sendable, Equatable {
    case browserAuthentication(
      displayContext: String,
      keyProfile: RappOperationDriver.KeyProfile,
      algorithm: RappOperationDriver.SignatureAlgorithm,
      digest: Data
    )
    /// A document signature, of a single document or a package (RAPP
    /// v26.12.29 §9.3).
    case documentSigning(
      document: RappSigningDocument,
      keyProfile: RappOperationDriver.KeyProfile,
      algorithm: RappOperationDriver.SignatureAlgorithm,
      digest: Data
    )
    case readAuthenticationCertificate
    case readSignatureCertificate
    case readTravel(RappTravelRequest)
    case webEidAuthentication(
      binding: RappWebEidBinding,
      keyProfile: RappOperationDriver.KeyProfile,
      algorithm: RappOperationDriver.SignatureAlgorithm,
      digest: Data
    )

    /// A qualified leaf and a document signature need the same continuous offer.
    public var requiresSigningAvailability: Bool {
      switch self {
      case .documentSigning, .readSignatureCertificate:
        true
      case .browserAuthentication, .webEidAuthentication, .readAuthenticationCertificate,
        .readTravel:
        false
      }
    }

    /// The answer `result` carries, when its kind is the one this
    /// operation asked for.
    public func response(for result: RappOperationResult) -> RappRequesterResponse? {
      switch (self, result) {
      case (.readTravel, .travel(let value)):
        .travel(value)

      case (.readAuthenticationCertificate, .certificate(let der)):
        der.isEmpty ? nil : .authenticationCertificate(der)

      case (.readSignatureCertificate, .certificate(let der)):
        der.isEmpty ? nil : .signatureCertificate(der)

      case (.browserAuthentication, .signature(let signature)),
        (.webEidAuthentication, .signature(let signature)),
        (.documentSigning, .signature(let signature)):
        signature.isEmpty ? nil : .signature(signature)

      default:
        nil
      }
    }

  }

  extension RappConnectionCoordinator {
    /// Asks the custodian for `operation`, granting it `lifetime`
    /// milliseconds.
    public func begin(_ operation: RappRequesterOperation, lifetime: UInt64) async throws {
      try Task.checkCancellation()
      switch operation {
      case .readTravel(let request):
        try await beginTravel(request)

      case .readAuthenticationCertificate:
        try await beginReadCertificate(
          signatureCertificate: false, expiresAfterMilliseconds: lifetime)

      case .readSignatureCertificate:
        try await beginReadCertificate(
          signatureCertificate: true, expiresAfterMilliseconds: lifetime)

      case .browserAuthentication(let context, let keyProfile, let algorithm, let digest):
        try await beginBrowserAuthentication(
          origin: context, keyProfile: keyProfile, algorithm: algorithm, digest: digest,
          expiresAfterMilliseconds: lifetime)

      case .webEidAuthentication(
        let binding, let keyProfile, let algorithm, let digest):
        try await beginWebEidAuthentication(
          binding: binding, keyProfile: keyProfile, algorithm: algorithm,
          digest: digest,
          expiresAfterMilliseconds: lifetime)

      case .documentSigning(let document, let keyProfile, let algorithm, let digest):
        try await beginSignDocument(
          document: document, keyProfile: keyProfile, algorithm: algorithm, digest: digest,
          expiresAfterMilliseconds: lifetime)
      }
    }
  }
#endif
