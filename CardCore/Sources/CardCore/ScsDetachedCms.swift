// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Minimal detached CMS SignedData for the SCS `cms-pades` form.
///
/// The caller supplies the document digest; the card signs the DER
/// SET of signed attributes (RFC 5652 section 5.4 and RFC 5035
/// section 3), and the finished SignedData carries the
/// certificate chain and the signature with the content itself
/// detached - the PAdES shape a signing service embeds into the
/// document (DVV SCS specification v1.3 §2.6.2).
public struct ScsDetachedCms {
  private let certificates: [Data]
  private let issuerName: Data
  private let serialNumber: Data
  private let digestOid: String
  private let ecdsaOid: String

  /// The DER SET of signed attributes: the exact bytes the card
  /// signs.
  public let signedAttributes: Data

  /// Prepares the attribute set for `digest` under `hashName`.
  ///
  /// Refuses a digest whose length does not match the named hash,
  /// and an empty chain - the leaf supplies the signer identifier.
  public static func prepare(
    digest: Data,
    certificates: [Data],
    hashName: String
  ) -> Result<Self, ScsTransactionError> {
    guard let hash = ScsKeyAlgorithm.hash(named: hashName) else {
      return .failure(.badRequest("unsupported CMS digest algorithm \(hashName)"))
    }
    guard digest.count == hash.digestByteCount else {
      return .failure(
        .badRequest(
          "\(hashName) digest must be \(hash.digestByteCount) bytes, got \(digest.count)"))
    }
    guard
      let leaf = certificates.first,
      let facts = CertificateFacts(der: leaf)
    else {
      return .failure(.badRequest("leaf certificate is not DER X.509"))
    }
    let algorithms: (digest: String, ecdsa: String)
    switch hash {
    case .sha256:
      algorithms = (SignOids.sha256, SignOids.ecdsaWithSha256)
    case .sha384:
      algorithms = (SignOids.sha384, SignOids.ecdsaWithSha384)
    case .sha512:
      algorithms = (SignOids.sha512, SignOids.ecdsaWithSha512)
    case .sha1, .sha224:
      return .failure(.badRequest("unsupported CMS digest algorithm"))
    }
    // RFC 5035 section 4 allows the certificate hash to be independent
    // of the content hash. Use the ESSCertIDv2 default for SHA-512 too.
    let attributes = QualifiedDocumentCms.signedAttributes(
      byteRangeDigest: digest, signerCertificate: leaf,
      digestAlgorithm: hash == .sha384 ? .sha384 : .sha256
    )
    return .success(
      Self(
        certificates: certificates,
        issuerName: facts.issuerName,
        serialNumber: facts.serialNumber,
        digestOid: algorithms.digest,
        ecdsaOid: algorithms.ecdsa,
        signedAttributes: attributes
      )
    )
  }

  /// Assembles the finished SignedData around the card's signature
  /// over `signedAttributes`.
  public func signedData(signature: Data, key: ScsKeyAlgorithm) throws -> Data {
    let algorithm: Data
    let encoded: Data
    switch key {
    case .ecdsa:
      guard let der = EcdsaSignature.derFromRawConcatenation(signature) else {
        throw ScsBackendFailure.signingUnavailable("invalid ECDSA signature")
      }
      encoded = der
      algorithm = DerEncoder.sequence([DerEncoder.objectIdentifier(ecdsaOid)])
    case .rsa:
      guard !signature.isEmpty else {
        throw ScsBackendFailure.signingUnavailable("empty RSA signature")
      }
      encoded = signature
      algorithm = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.rsaEncryption), DerEncoder.null(),
      ])
    }
    let digestAlgorithm = DerEncoder.sequence([
      DerEncoder.objectIdentifier(digestOid),
      DerEncoder.null(),
    ])
    let signerIdentifier = DerEncoder.sequence([
      issuerName,
      DerEncoder.unsignedInteger(serialNumber),
    ])
    let signerInfo = DerEncoder.sequence([
      DerEncoder.integer(SignOids.signerInfoVersion),
      signerIdentifier,
      digestAlgorithm,
      DerEncoder.retagged(signedAttributes, to: DerValues.tagContext0Constructed),
      algorithm,
      DerEncoder.octetString(encoded),
    ])
    let content = DerEncoder.sequence([
      DerEncoder.integer(SignOids.cmsVersion),
      DerEncoder.setOf([digestAlgorithm]),
      DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.data)]),
      DerEncoder.tlv(
        DerValues.tagContext0Constructed,
        certificates.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)
      ),
      DerEncoder.setOf([signerInfo]),
    ])
    return DerEncoder.sequence([
      DerEncoder.objectIdentifier(SignOids.signedData),
      DerEncoder.tlv(DerValues.tagContext0Constructed, content),
    ])
  }
}
