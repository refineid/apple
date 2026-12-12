// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// CAdES verification (ETSI EN 319 122-1): attached (`.p7m`) and detached
/// (`.p7s` paired with its external content).
///
/// Follows the same baseline level rules as PAdES and XAdES:
/// - B-B: content digest and signature verify with ESS signing-certificate binding.
/// - B-T: an anchored `signature-time-stamp` (or `archive-time-stamp-v3`) proves existence.
/// - B-LT: revocation values carried in `SignedData.crls` answer the anchored path.
/// - B-LTA: an anchored `archive-time-stamp-v3` with a valid `ats-hash-index-v3`
///   covers certificates and revocation values answering the path.
extension DocumentVerification {
  /// Verifies one CMS SignedData file in the CAdES profile.
  internal static func verifyCades(
    _ cms: Data,
    detachedContent: Data?,
    anchors: TrustAnchors,
    now: Date
  ) throws -> DocumentReport {
    guard let signedData = CmsSignedData(in: cms) else {
      throw Failure.unreadable
    }
    if signedData.hasNoSignerInfos(in: cms) {
      throw Failure.noSignatures
    }
    let signedOctets = try Self.cadesSignedOctets(
      signedData: signedData, cms: cms, detachedContent: detachedContent)
    let profile = CmsSignerVerification.Profile(
      requiresSigningCertificate: true,
      forbidsSigningTime: false
    )
    guard
      let outcome = CmsSignerVerification.verify(
        cms: cms,
        signedOctets: signedOctets,
        profile: profile,
        allowAttachedContent: detachedContent == nil
      )
    else {
      return DocumentReport(signatures: [.unsupported], documentTimestamps: [])
    }
    var evidence = ValidationEvidence()
    evidence.add(cms: cms)
    let facts = Self.cadesSignatureFacts(
      context: CadesArchiveTimestamp.Context(
        cms: cms,
        signedData: signedData,
        signedOctets: signedOctets,
        signerCertificate: outcome.signerCertificate,
        archiveFields: outcome.archiveFields,
        unsignedAttributes: outcome.unsignedAttributes,
        evidence: evidence,
        anchors: anchors,
        now: now
      ),
      outcome: outcome
    )
    guard let report = Self.report(facts, evidence: evidence, anchors: anchors, now: now) else {
      return DocumentReport(signatures: [.unsupported], documentTimestamps: [])
    }
    return DocumentReport(signatures: [.judged(report)], documentTimestamps: [])
  }

  private static func cadesSignedOctets(
    signedData: CmsSignedData,
    cms: Data,
    detachedContent: Data?
  ) throws -> Data {
    if let detachedContent {
      guard signedData.isDetachedData(in: cms) else {
        throw Failure.unsupportedProfile
      }
      return detachedContent
    }
    if signedData.isDetachedData(in: cms) {
      throw Failure.detachedContentRequired
    }
    guard let attached = signedData.attachedOctetString(contentType: SignOids.data, in: cms) else {
      throw Failure.unsupportedProfile
    }
    return attached
  }

  private static func cadesSignatureFacts(
    context: CadesArchiveTimestamp.Context,
    outcome: CmsSignerVerification.Outcome
  ) -> SignatureFacts {
    let timestamps = outcome.timestampTokens.map { token in
      TimestampJudge.state(
        of: token,
        imprintMatches: { digest, expected in
          digest.hash(outcome.signatureValue) == expected
        },
        evidence: context.evidence,
        anchors: context.anchors,
        now: context.now
      )
    }
    let archiveCandidates = CadesArchiveTimestamp.candidates(in: context)
    let embeddedRevocation = CmsCertificates.revocationInformation(in: context.cms)
    return SignatureFacts(
      signerCertificate: outcome.signerCertificate,
      documentIntact: outcome.documentIntact,
      signatureValid: outcome.signatureValid,
      timestamps: timestamps,
      creditedProofs: archiveCandidates.compactMap(\.state.provenTime),
      coversWholeDocument: true,
      changesAfterSigning: [],
      archiveTimestamps: archiveCandidates,
      longTermValues: RevocationValues(
        ocspResponses: embeddedRevocation.ocspResponses,
        revocationLists: embeddedRevocation.revocationLists
      )
    )
  }
}
