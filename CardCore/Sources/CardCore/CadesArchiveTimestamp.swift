// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// Parses and judges CAdES `archive-time-stamp-v3` unsigned attributes
/// (ETSI EN 319 122-1 clauses 5.5.2 and 5.5.3).
///
/// Each `archive-time-stamp-v3` attribute must hold exactly one token whose
/// own unsigned attributes carry exactly one `ats-hash-index-v3` value. Every
/// hash listed in that index must match a certificate, revocation choice or
/// unsigned attribute value carried by the outer signature; only the material
/// listed in the index counts as covered by the archive timestamp.
internal enum CadesArchiveTimestamp {
  /// One parsed `ATSHashIndexV3` structure.
  internal struct HashIndex {
    internal let algorithm: CmsSignerVerification.Digest
    internal let certificates: [Data]
    internal let revocations: [Data]
    internal let unsignedAttributes: [Data]
  }

  /// One parsed revocation choice from `SignedData.crls`.
  internal enum RevocationEntry {
    case crl(Data)
    case ocsp(Data)
    case other
  }

  /// Context of the outer CAdES signature being archived.
  internal struct Context {
    internal let cms: Data
    internal let signedData: CmsSignedData
    internal let signedOctets: Data
    internal let signerCertificate: Data
    internal let archiveFields: Data
    internal let unsignedAttributes: DerReader.Element?
    internal let evidence: ValidationEvidence
    internal let anchors: TrustAnchors
    internal let now: Date
  }

  /// Maximum hashes accepted in one `ATSHashIndexV3` list.
  internal static let maximumHashIndexEntries = 4_096

  /// Evaluates every `archive-time-stamp-v3` and `archive-time-stamp` (v2)
  /// unsigned attribute in encoded order.
  internal static func candidates(
    in context: Context
  ) -> [DocumentVerification.ArchiveCandidate] {
    guard let unsigned = context.unsignedAttributes else { return [] }
    let v3Oid = DerEncoder.objectIdentifier(SignOids.archiveTimestampV3)
    let v2Oid = DerEncoder.objectIdentifier(SignOids.archiveTimestampV2)
    var results: [DocumentVerification.ArchiveCandidate] = []
    var reader = DerReader(context.cms, within: unsigned)
    while let attribute = reader.next() {
      var parts = DerReader(context.cms, within: attribute)
      guard
        attribute.tag == DerValues.tagSequence,
        let typeElement = parts.next(),
        typeElement.tag == DerValues.tagObjectIdentifier,
        let valuesElement = parts.next(),
        valuesElement.tag == DerValues.tagSet,
        parts.isAtEnd
      else { continue }
      let oidBytes = parts.data(of: typeElement)
      guard oidBytes == v3Oid || oidBytes == v2Oid else { continue }
      let values = Self.attributeValues(in: context.cms, valuesElement: valuesElement)
      if oidBytes == v2Oid {
        for _ in values {
          results.append(Self.emptyCandidate(state: .unsupported))
        }
        continue
      }
      if values.count == 1, let token = values.first {
        results.append(Self.evaluateV3(token: token, context: context))
      } else {
        results.append(Self.emptyCandidate(state: .invalid))
      }
    }
    return results
  }

  /// Evaluates one `archive-time-stamp-v3` token against `context`.
  private static func evaluateV3(
    token: Data,
    context: Context
  ) -> DocumentVerification.ArchiveCandidate {
    guard
      let contentTypeElement = context.signedData.encapsulatedContentTypeElement(in: context.cms),
      let indexDer = Self.soleAtsHashIndexV3(in: token),
      let index = Self.parseHashIndex(indexDer)
    else {
      return Self.emptyCandidate(state: .invalid)
    }
    let algorithm = index.algorithm
    let certMap = Self.certificateHashMap(
      in: context.cms, signedData: context.signedData, algorithm: algorithm)
    let revMap = Self.revocationHashMap(
      in: context.cms, signedData: context.signedData, algorithm: algorithm)
    let attrSet = Self.unsignedAttributeHashSet(
      in: context.cms, unsigned: context.unsignedAttributes, algorithm: algorithm)

    let allPresent =
      index.certificates.allSatisfy { certMap[$0] != nil }
      && index.revocations.allSatisfy { revMap[$0] != nil }
      && index.unsignedAttributes.allSatisfy { attrSet.contains($0) }
    guard allPresent else {
      return Self.emptyCandidate(state: .invalid)
    }

    let coveredCertificates = Self.coveredCertificates(
      hashes: index.certificates, map: certMap, excluding: context.signerCertificate)
    let coveredRevocation = Self.coveredRevocation(hashes: index.revocations, map: revMap)

    var imprintInput = Data()
    imprintInput.append(DerReader(context.cms).data(of: contentTypeElement))
    imprintInput.append(algorithm.hash(context.signedOctets))
    imprintInput.append(context.archiveFields)
    imprintInput.append(indexDer)

    let judged = TimestampJudge.judged(
      token,
      imprintMatches: { tokenDigest, expected in
        tokenDigest == algorithm && tokenDigest.hash(imprintInput) == expected
      },
      evidence: context.evidence,
      anchors: context.anchors,
      now: context.now
    )
    return DocumentVerification.ArchiveCandidate(
      state: judged.state,
      covered: coveredRevocation,
      coveredCertificates: coveredCertificates,
      validUntil: judged.validUntil
    )
  }

  private static func coveredCertificates(
    hashes: [Data],
    map: [Data: Data],
    excluding signerCertificate: Data
  ) -> [Data] {
    var covered: [Data] = []
    for hash in hashes {
      guard
        let cert = map[hash],
        cert != signerCertificate,
        !covered.contains(cert)
      else { continue }
      covered.append(cert)
    }
    return covered
  }

  private static func coveredRevocation(
    hashes: [Data],
    map: [Data: RevocationEntry]
  ) -> DocumentVerification.RevocationValues {
    var ocspResponses: [Data] = []
    var revocationLists: [Data] = []
    for hash in hashes {
      switch map[hash] {
      case .crl(let der):
        revocationLists.append(der)

      case .ocsp(let der):
        ocspResponses.append(der)

      case .other, nil:
        break
      }
    }
    return DocumentVerification.RevocationValues(
      ocspResponses: ocspResponses,
      revocationLists: revocationLists
    )
  }

  private static func emptyCandidate(
    state: TimestampState
  ) -> DocumentVerification.ArchiveCandidate {
    DocumentVerification.ArchiveCandidate(
      state: state,
      covered: DocumentVerification.RevocationValues(ocspResponses: [], revocationLists: []),
      coveredCertificates: [],
      validUntil: nil
    )
  }
}
