// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// MSE:SET control-reference objects (FINEID S1 v4.2 section 3.6 and
/// RIA ID1 Developer Guide 2025 sections 9.5.1 and 9.6).
extension CommandApdu {
  /// Only the combinations defined by each card profile are encodable.
  private struct SigningEnvironment {
    let template: UInt8
    let mechanism: Data
    let keyReference: UInt8

    init(algorithm: SigningAlgorithm, keyReference: UInt8) {
      template = Iso7816Values.mseDigitalSignatureTemplateP2
      mechanism = Data([algorithm.reference])
      self.keyReference = keyReference
    }

    init(estonian2018 key: CardSigningKey) {
      switch key {
      case .authentication:
        template = Iso7816Values.mseAuthenticationTemplateP2
        mechanism = Data(EstonianEidValues.authenticationMechanism2018.transmittedOctets)
        keyReference = EstonianEidValues.authKeyReference2018
      case .qualifiedSignature:
        template = Iso7816Values.mseDigitalSignatureTemplateP2
        mechanism = Data(EstonianEidValues.signatureMechanism2018.transmittedOctets)
        keyReference = EstonianEidValues.qualifiedKeyReference2018
      }
    }
  }

  /// MANAGE SECURITY ENVIRONMENT: SET the Digital Signature Template to
  /// a signing key and algorithm (FINEID S1 v4.2 section 3.6).
  ///
  /// The data field is two control-reference data objects: the
  /// algorithm reference, then the key reference. PSO:CDS produces
  /// the signature using the selected key and algorithm. The card
  /// verifies the key's PIN separately.
  public static func selectSigningEnvironment(
    algorithm: SigningAlgorithm,
    key: CardSigningKey
  ) -> Self {
    selectSigningEnvironment(algorithm: algorithm, keyReference: key.reference)
  }

  /// `selectSigningEnvironment(algorithm:key:)` with an explicit key
  /// reference byte, for a numbering where the byte is not the key's
  /// own: a key local to the current DF carries bit 8 over its number
  /// (IAS-ECC v1.0.1 section 4.4), which is how the organization card's
  /// qualified key is named inside DF.ESIGN.
  public static func selectSigningEnvironment(
    algorithm: SigningAlgorithm,
    keyReference: UInt8
  ) -> Self {
    selectEnvironment(SigningEnvironment(algorithm: algorithm, keyReference: keyReference))
  }

  /// EstEID 2018 binds the key to both its template and its mechanism.
  public static func selectEstonian2018Environment(key: CardSigningKey) -> Self {
    selectEnvironment(SigningEnvironment(estonian2018: key))
  }

  private static func selectEnvironment(_ environment: SigningEnvironment) -> Self {
    let algorithm = DerEncoder.tlv(
      FineidValues.crdoAlgorithmReferenceTag, environment.mechanism)
    let key = DerEncoder.tlv(FineidValues.crdoKeyReferenceTag, Data([environment.keyReference]))
    // Both reference encodings fit short Lc by construction.
    let header = Data([
      Iso7816Values.classInterindustry,
      Iso7816Values.insManageSecurityEnvironment,
      Iso7816Values.mseSetP1,
      environment.template,
      UInt8(algorithm.count + key.count),
    ])
    return Self(encoded: header + algorithm + key)
  }
}
