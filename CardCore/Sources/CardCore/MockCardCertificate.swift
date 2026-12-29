// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security

/// Creates and primes synthetic mock identity cards and valid X.509 certificates
/// for local testing, simulator qualification, and developer demonstrations.
public enum MockCardCertificate {
  // MARK: Static Properties

  private static let qualifiedSerial = 2
  private static let commonNameOid = "2.5.4.3"
  private static let organizationNameOid = "2.5.4.10"
  private static let basicConstraintsOid = "2.5.29.19"
  private static let keyUsageOid = "2.5.29.15"
  private static let ecdsaSha256Oid = "1.2.840.10045.4.3.2"
  private static let x509V3Version = 2
  @usableFromInline internal static let defaultSerialNumber = 1
  private static let tagContextSpecific0: UInt8 = 160
  private static let tagContextSpecific3: UInt8 = 163
  private static let tagUtf8String: UInt8 = 12
  private static let tagGeneralizedTime: UInt8 = 24
  private static let tagBitString: UInt8 = 3
  private static let tagBoolean: UInt8 = 1
  private static let tagOctetString: UInt8 = 4
  private static let booleanTrueByte: UInt8 = 255
  private static let unusedBitsZeroByte: UInt8 = 0
  /// Empty-history PC/SC answer from the virtual contactless reader.
  private static let defaultAtr: Data = {
    typealias Format = AnswerToResetValues
    let body = Data([
      Format.announcesProtocol, Format.contactlessFirstProtocol, Format.contactlessLastProtocol,
    ])
    return Data([Format.directConvention]) + body + Data([body.reduce(0, ^)])
  }()

  /// The chip serial a synthetic identity reports by default; an invalid
  /// constant is a programmer error caught at first use.
  public static let syntheticChipSerial: ChipSerial = {
    guard let serial = ChipSerial(value: "XA1234567") else {
      preconditionFailure("invalid synthetic chip serial")
    }
    return serial
  }()

  // MARK: Static Functions

  /// Generates a valid self-signed P-256 ECDSA X.509 certificate DER.
  ///
  /// The subject names the organisation when one is given, as an
  /// organisation card's certificate does.
  public static func makeCertificate(
    commonName: String = "DOE JANE 12345678N",
    organizationName: String? = nil,
    serialNumber: Int = defaultSerialNumber,
    role: CardSigningKey = .authentication
  ) throws -> Data {
    try makeCertificate(
      key: P256.Signing.PrivateKey(), commonName: commonName, organizationName: organizationName,
      serialNumber: serialNumber, role: role)
  }

  /// Lets a synthetic card sign a test challenge with the certificate's key.
  internal static func makeCertificate(
    key privateKey: P256.Signing.PrivateKey,
    commonName: String,
    organizationName: String?,
    serialNumber: Int,
    role: CardSigningKey
  ) throws -> Data {
    let sigAlg = DerEncoder.sequence([DerEncoder.objectIdentifier(ecdsaSha256Oid)])
    let tbsCertificate = buildTbsCertificate(
      subjectPublicKeyInfo: privateKey.publicKey.derRepresentation,
      subject: subjectName(commonName: commonName, organizationName: organizationName),
      serialNumber: serialNumber,
      sigAlg: sigAlg,
      role: role
    )
    let signature = try privateKey.signature(for: tbsCertificate)
    let derSignature = signature.derRepresentation
    return DerEncoder.sequence([
      tbsCertificate,
      sigAlg,
      DerEncoder.tlv(tagBitString, Data([unusedBitsZeroByte]) + derSignature),
    ])
  }

  #if DEBUG
    /// Mint a role-specific virtual leaf for an ES384 transaction.
    internal static func scsLeaf(
      key: P384.Signing.PrivateKey, role: CardSigningKey
    ) throws -> Data {
      let algorithm = DerEncoder.sequence([DerEncoder.objectIdentifier(SignOids.ecdsaWithSha384)])
      let certificate = buildTbsCertificate(
        subjectPublicKeyInfo: key.publicKey.derRepresentation,
        subject: subjectName(commonName: "Virtual SCS Card", organizationName: nil),
        serialNumber: role == .authentication ? defaultSerialNumber : qualifiedSerial,
        sigAlg: algorithm, role: role)
      let signature = try key.signature(for: certificate).derRepresentation
      let bits = DerEncoder.tlv(tagBitString, Data([unusedBitsZeroByte]) + signature)
      return DerEncoder.sequence([certificate, algorithm, bits])
    }
  #endif

  /// A Name of one relative name per attribute: the organisation when
  /// given, then the common name.
  private static func subjectName(commonName: String, organizationName: String?) -> Data {
    let organization = organizationName.map { relativeName(oid: organizationNameOid, $0) }
    let common = relativeName(oid: commonNameOid, commonName)
    return DerEncoder.sequence([organization, common].compactMap(\.self))
  }

  private static func relativeName(oid: String, _ value: String) -> Data {
    DerEncoder.setOf([
      DerEncoder.sequence([
        DerEncoder.objectIdentifier(oid),
        DerEncoder.tlv(tagUtf8String, Data(value.utf8)),
      ])
    ])
  }

  private static func keyUsage(for role: CardSigningKey) -> Data {
    // RFC 5280, section 4.2.1.3. Give each test leaf only its own usage.
    let bit =
      switch role {
      case .authentication:
        CertificateFacts.digitalSignatureKeyUsageBit
      case .qualifiedSignature:
        CertificateFacts.contentCommitmentKeyUsageBit
      }
    return DerEncoder.sequence([
      DerEncoder.objectIdentifier(keyUsageOid),
      DerEncoder.tlv(tagBoolean, Data([booleanTrueByte])),
      DerEncoder.tlv(
        tagOctetString,
        DerEncoder.tlv(
          tagBitString,
          Data([
            UInt8(bit.trailingZeroBitCount), bit,
          ]))
      ),
    ])
  }

  private static func buildTbsCertificate(
    subjectPublicKeyInfo: Data,
    subject name: Data,
    serialNumber: Int,
    sigAlg: Data,
    role: CardSigningKey
  ) -> Data {
    let version = DerEncoder.tlv(tagContextSpecific0, DerEncoder.integer(x509V3Version))
    let serial = DerEncoder.integer(serialNumber)
    let validity = DerEncoder.sequence([
      DerEncoder.tlv(tagGeneralizedTime, Data("20250101000000Z".utf8)),
      DerEncoder.tlv(tagGeneralizedTime, Data("20350101000000Z".utf8)),
    ])
    let basicConstraints = DerEncoder.sequence([
      DerEncoder.objectIdentifier(basicConstraintsOid),
      DerEncoder.tlv(tagBoolean, Data([booleanTrueByte])),
      DerEncoder.tlv(tagOctetString, DerEncoder.sequence([])),
    ])
    let extensions = DerEncoder.tlv(
      tagContextSpecific3,
      DerEncoder.sequence([basicConstraints, keyUsage(for: role)])
    )
    return DerEncoder.sequence([
      version,
      serial,
      sigAlg,
      name,
      validity,
      name,
      subjectPublicKeyInfo,
      extensions,
    ])
  }

  /// Primes a synthetic identity into the device's PrimeStore.
  @discardableResult
  public static func primeSyntheticIdentity(
    holderName: String = "DOE JANE 12345678N",
    chipSerial: ChipSerial = syntheticChipSerial,
    certificate: Data? = nil
  ) -> Bool {
    do {
      let certDER = try certificate ?? makeCertificate(commonName: holderName)
      guard
        let identity = PrimedIdentity(
          can: "123456",
          certificate: certDER,
          issuer: nil,
          chipSerial: chipSerial,
          activationCheck: .passed
        ),
        let lookupID = PrimeLookupIdentifier(answerToReset: defaultAtr)
      else {
        return false
      }
      return PrimeStore.store(identity, forLookup: lookupID) == errSecSuccess
    } catch {
      return false
    }
  }
}
