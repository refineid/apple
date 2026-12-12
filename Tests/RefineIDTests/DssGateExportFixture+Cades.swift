// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

#if DEBUG && os(macOS)

  import CryptoKit
  import Foundation
  import Security
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  /// Synthetic CAdES-B-LTA (attached `.p7m` and detached `.p7s`) builder for
  /// the DSS gate and own-verifier round-trip tests.
  extension DssGateExportFixture {
    private struct CadesMaterial {
      let content: Data
      let contentDigest: Data
      let archiveFields: Data
      let signatureValue: Data
      let certificates: [Data]
      let crls: [Data]
    }

    /// Detached content signed by the synthetic CAdES-B-LTA signature.
    internal static let cadesDetachedContent = Data("Terms agreed under the CAdES DSS gate.".utf8)

    /// Builds a CAdES-B-LTA signature (attached when `attached` is true,
    /// detached when false) using the same synthetic CA, TSA, and CRLs as the
    /// PAdES and ASiC-E DSS gate fixtures.
    internal static func signedCades(
      _ authorities: DssGateAuthorities,
      attached: Bool
    ) async throws -> Data {
      let material = try Self.prepareCadesMaterial(authorities)
      return try await TimestampClient.forOneDocument {
        try await Self.assembledCades(material: material, attached: attached)
      }
    }

    private static func prepareCadesMaterial(
      _ authorities: DssGateAuthorities
    ) throws -> CadesMaterial {
      let content = Self.cadesDetachedContent
      let contentDigest = Data(SHA384.hash(data: content))
      let signedAttributesSet = Self.cadesSignedAttributes(
        contentDigest: contentDigest,
        signerCertificate: authorities.holderCertificate,
        signedAt: Date()
      )
      let signatureValue = try DebugTimestampAuthority.sign(
        Data(SHA384.hash(data: signedAttributesSet)),
        key: authorities.holderKey,
        algorithm: .rsaSignatureDigestPKCS1v15SHA384
      )
      let archiveFields = try Self.signerArchiveFields(
        signedAttributesSet: signedAttributesSet,
        signatureValue: signatureValue,
        signerCertificate: authorities.holderCertificate
      )
      return CadesMaterial(
        content: content,
        contentDigest: contentDigest,
        archiveFields: archiveFields,
        signatureValue: signatureValue,
        certificates: [
          authorities.holderCertificate,
          authorities.caCertificate,
          authorities.timestampAuthority.certificate,
          authorities.timestampCaCertificate,
        ],
        crls: [
          try authorities.revocationList(),
          try authorities.timestampCaRevocationList(),
        ]
      )
    }

    private static func assembledCades(
      material: CadesMaterial,
      attached: Bool
    ) async throws -> Data {
      let sigTimestamp = try await TimestampClient.token(
        over: QualifiedDocumentCms.signatureTimestampDigest(signatureValue: material.signatureValue)
      ).token
      let sigTsAttrType = DerEncoder.objectIdentifier(SignOids.signatureTimestampToken)
      let sigTsAttribute = DerEncoder.sequence([sigTsAttrType, DerEncoder.setOf([sigTimestamp])])
      let sha384Algorithm = DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.sha384)])
      let atsHashIndexV3 = Self.atsHashIndexV3(
        sha384Algorithm: sha384Algorithm,
        certificates: material.certificates,
        crls: material.crls,
        sigTsCombined: sigTsAttrType + sigTimestamp
      )
      let archiveToken = try await Self.archiveTimestampToken(
        material: material,
        atsHashIndexV3: atsHashIndexV3
      )
      let archiveAttribute = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.archiveTimestampV3),
        DerEncoder.setOf([archiveToken]),
      ])
      let unsignedAttributes = DerEncoder.tlv(
        DerValues.tagContext1Constructed,
        sigTsAttribute + archiveAttribute
      )
      let signerInfo = DerEncoder.sequence([material.archiveFields, unsignedAttributes])
      return Self.wrapSignedData(
        sha384Algorithm: sha384Algorithm,
        material: material,
        signerInfo: signerInfo,
        attached: attached
      )
    }

    private static func atsHashIndexV3(
      sha384Algorithm: Data,
      certificates: [Data],
      crls: [Data],
      sigTsCombined: Data
    ) -> Data {
      let certHashes = certificates.map { cert in
        DerEncoder.octetString(Data(SHA384.hash(data: cert)))
      }
      let crlHashes = crls.map { crl in
        DerEncoder.octetString(Data(SHA384.hash(data: crl)))
      }
      return DerEncoder.sequence([
        sha384Algorithm,
        DerEncoder.sequence(certHashes),
        DerEncoder.sequence(crlHashes),
        DerEncoder.sequence([DerEncoder.octetString(Data(SHA384.hash(data: sigTsCombined)))]),
      ])
    }

    private static func archiveTimestampToken(
      material: CadesMaterial,
      atsHashIndexV3: Data
    ) async throws -> Data {
      var imprintInput = Data()
      imprintInput.append(DerEncoder.objectIdentifier(SignOids.data))
      imprintInput.append(material.contentDigest)
      imprintInput.append(material.archiveFields)
      imprintInput.append(atsHashIndexV3)
      let rawArchiveToken = try await TimestampClient.token(
        over: Data(SHA384.hash(data: imprintInput))
      ).token
      return try Self.attachingAtsHashIndexV3(atsHashIndexV3, to: rawArchiveToken)
    }

    private static func wrapSignedData(
      sha384Algorithm: Data,
      material: CadesMaterial,
      signerInfo: Data,
      attached: Bool
    ) -> Data {
      let encapsulatedContentInfo: Data
      if attached {
        encapsulatedContentInfo = DerEncoder.sequence([
          DerEncoder.objectIdentifier(SignOids.data),
          DerEncoder.tlv(
            DerValues.tagContext0Constructed, DerEncoder.octetString(material.content)),
        ])
      } else {
        encapsulatedContentInfo = DerEncoder.sequence([
          DerEncoder.objectIdentifier(SignOids.data)
        ])
      }
      let signedData = DerEncoder.sequence([
        DerEncoder.integer(SignOids.cmsVersion),
        DerEncoder.setOf([sha384Algorithm]),
        encapsulatedContentInfo,
        DerEncoder.tlv(DerValues.tagContext0Constructed, Data(material.certificates.joined())),
        DerEncoder.tlv(DerValues.tagContext1Constructed, Data(material.crls.joined())),
        DerEncoder.setOf([signerInfo]),
      ])
      return DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.signedData),
        DerEncoder.tlv(DerValues.tagContext0Constructed, signedData),
      ])
    }

    /// Builds CAdES-BASELINE-B signed attributes (`content-type`, `signing-time`,
    /// `message-digest`, `signing-certificate-v2`) in canonical DER `SET OF` order.
    private static func cadesSignedAttributes(
      contentDigest: Data,
      signerCertificate: Data,
      signedAt: Date
    ) -> Data {
      let contentTypeAttr = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.contentType),
        DerEncoder.setOf([DerEncoder.objectIdentifier(SignOids.data)]),
      ])
      let signingTimeAttr = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.signingTime),
        DerEncoder.setOf([Self.utcTime(signedAt)]),
      ])
      let messageDigestAttr = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.messageDigest),
        DerEncoder.setOf([DerEncoder.octetString(contentDigest)]),
      ])
      let certHash = Data(SHA384.hash(data: signerCertificate))
      let essCertIdV2 = DerEncoder.sequence([
        DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.sha384)]),
        DerEncoder.octetString(certHash),
      ])
      let signingCertV2Attr = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.signingCertificateV2),
        DerEncoder.setOf([DerEncoder.sequence([DerEncoder.sequence([essCertIdV2])])]),
      ])
      return DerEncoder.setOf([
        contentTypeAttr,
        signingTimeAttr,
        messageDigestAttr,
        signingCertV2Attr,
      ])
    }

    /// Encodes `date` as ASN.1 `UTCTime` (`YYMMDDHHMMSSZ`, RFC 5280 §4.1.2.5.1).
    private static func utcTime(_ date: Date) -> Data {
      let formatter = DateFormatter()
      formatter.calendar = Calendar(identifier: .gregorian)
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "yyMMddHHmmss'Z'"
      return DerEncoder.tlv(DerValues.tagUtcTime, Data(formatter.string(from: date).utf8))
    }

    /// Encodes SignerInfo fields `version` through `signature` inclusive.
    private static func signerArchiveFields(
      signedAttributesSet: Data,
      signatureValue: Data,
      signerCertificate: Data
    ) throws -> Data {
      guard let facts = CertificateFacts(der: signerCertificate) else {
        throw DssGateAuthorities.Failure.signature
      }
      var implicitSignedAttrs = signedAttributesSet
      implicitSignedAttrs[implicitSignedAttrs.startIndex] = DerValues.tagContext0Constructed
      let issuerAndSerial = DerEncoder.sequence([
        facts.issuerName,
        DerEncoder.tlv(DerValues.tagInteger, facts.serialNumber),
      ])
      let digestAlgorithm = DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.sha384)])
      let signatureAlgorithm = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.sha384WithRsa),
        DerEncoder.null(),
      ])
      return DerEncoder.integer(SignOids.signerInfoVersion)
        + issuerAndSerial
        + digestAlgorithm
        + implicitSignedAttrs
        + signatureAlgorithm
        + DerEncoder.octetString(signatureValue)
    }

    /// Adds `ats-hash-index-v3` as an unsigned attribute on an RFC 3161
    /// timestamp token's sole `SignerInfo` without touching signed attributes.
    private static func attachingAtsHashIndexV3(
      _ atsHashIndexV3: Data,
      to token: Data
    ) throws -> Data {
      guard
        let parsed = CmsSignedData(in: token),
        let signerElement = parsed.soleSignerInfoElement(in: token),
        let fields = CmsSignedData.signerFields(of: signerElement, in: token)
      else {
        throw DssGateAuthorities.Failure.signature
      }
      let indexAttribute = DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.atsHashIndexV3),
        DerEncoder.setOf([atsHashIndexV3]),
      ])
      var existingUnsignedContent = Data()
      if let existing = fields.unsignedAttributes {
        existingUnsignedContent = DerReader(token).contentData(of: existing)
      }
      let newUnsigned = DerEncoder.tlv(
        DerValues.tagContext1Constructed,
        existingUnsignedContent + indexAttribute
      )
      let archiveBody = token.subdata(in: fields.archiveFieldsRange)
      let rebuiltSigner = DerEncoder.sequence([archiveBody, newUnsigned])
      let rebuiltSigners = DerEncoder.setOf([rebuiltSigner])

      var signedDataBody = Data(
        token[parsed.element.content.lowerBound..<parsed.signerInfos.raw.lowerBound]
      )
      signedDataBody.append(rebuiltSigners)
      let rebuiltSignedData = DerEncoder.tlv(DerValues.tagSequence, signedDataBody)
      return DerEncoder.sequence([
        DerEncoder.objectIdentifier(SignOids.signedData),
        DerEncoder.tlv(DerValues.tagContext0Constructed, rebuiltSignedData),
      ])
    }
  }

#endif
