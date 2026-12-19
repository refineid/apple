// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The dedicated home for ICAO Doc 9303 eMRTD and BSI TR-03110 wire values.
///
/// Sources: ICAO Doc 9303 Part 10 (LDS: file identifiers, short file
/// identifiers, data-group tags), Part 11 (Chip and Active Authentication),
/// BSI TR-03110-3 (SecurityInfos, MSE:Set AT key reference), ISO/IEC 9796-2
/// (Active Authentication signature format), and ISO/IEC 7816-4 (READ BINARY
/// short-file-identifier addressing). Values are cross-checked against the
/// Rust reference implementation (`refineid-emrtd`, `refineid-pace`).
internal enum TravelDocumentValues {
  // MARK: Files (ICAO Doc 9303 Part 10 section 4.6)

  /// EF.DG1: machine readable zone.
  internal static let fileIdDataGroup1: UInt16 = 0x0101

  /// EF.DG2: encoded face.
  internal static let fileIdDataGroup2: UInt16 = 0x0102

  /// EF.DG14: security options (Chip Authentication SecurityInfos).
  internal static let fileIdDataGroup14: UInt16 = 0x010E

  /// EF.DG15: Active Authentication public key.
  internal static let fileIdDataGroup15: UInt16 = 0x010F

  /// EF.SOD: document security object.
  internal static let fileIdSecurityObject: UInt16 = 0x011D

  /// Short file identifier of EF.DG1, the Chip Authentication probe target.
  internal static let shortFileIdDataGroup1: UInt8 = 0x01

  /// Short file identifier of EF.DG2.
  internal static let shortFileIdDataGroup2: UInt8 = 0x02

  /// Short file identifier of EF.DG7.
  internal static let shortFileIdDataGroup7: UInt8 = 0x07

  /// Short file identifier of EF.DG11 (additional personal details).
  internal static let shortFileIdDataGroup11: UInt8 = 0x0B

  /// Short file identifier of EF.DG12 (additional document details).
  internal static let shortFileIdDataGroup12: UInt8 = 0x0C

  /// Short file identifier of EF.DG14.
  internal static let shortFileIdDataGroup14: UInt8 = 0x0E

  /// Short file identifier of EF.DG15.
  internal static let shortFileIdDataGroup15: UInt8 = 0x0F

  /// Short file identifier of EF.SOD.
  internal static let shortFileIdSecurityObject: UInt8 = 0x1D

  /// Length of the initial SFI header probe when reading an eMRTD file.
  internal static let headerProbeLength: Int = 4

  /// Minimum bytes in a BER-TLV header (tag plus first length octet).
  internal static let minimumHeaderByteCount: Int = 2

  /// Maximum long-form length octets accepted for eMRTD files.
  internal static let maximumLengthOctets: Int = 2

  /// Multi-byte tag mask in ISO/IEC 8825-1 section 8.1.2.4.2.
  internal static let multiByteTagMask: UInt8 = 0x1F

  /// Highest short file identifier ISO/IEC 7816-4 section 7.2.2 allows.
  internal static let shortFileIdMaximum: UInt8 = 0x1E

  /// READ BINARY P1 bit selecting short-file-identifier addressing
  /// (ISO/IEC 7816-4 section 11.2.3): P1 = `80 | SFI`, P2 = 8-bit offset.
  internal static let readBinaryShortFileFlag: UInt8 = 0x80

  // MARK: Data-group templates

  /// EF.DG1 template tag.
  internal static let dataGroup1Tag: UInt8 = 0x61

  /// MRZ element inside EF.DG1, first byte of `5F 1F`.
  internal static let machineReadableZoneTagFirst: UInt8 = 0x5F

  /// MRZ element inside EF.DG1, second byte of `5F 1F`.
  internal static let machineReadableZoneTagSecond: UInt8 = 0x1F

  /// EF.DG14 template tag (`[APPLICATION 14]`).
  internal static let dataGroup14Tag: UInt8 = 0x6E

  /// EF.DG15 template tag (`[APPLICATION 15]`).
  internal static let dataGroup15Tag: UInt8 = 0x6F

  // MARK: Machine Readable Zone (ICAO Doc 9303 Parts 3, 4, 5, and 11)

  /// Total ASCII length of a TD1 MRZ (3 lines x 30 characters).
  internal static let mrzTd1Length: Int = 90

  /// Length of one TD1 MRZ line.
  internal static let mrzTd1LineLength: Int = 30

  /// Total ASCII length of a TD3 MRZ (2 lines x 44 characters).
  internal static let mrzTd3Length: Int = 88

  /// Length of one TD3 MRZ line.
  internal static let mrzTd3LineLength: Int = 44

  /// Standard MRZ document-number field length (padded with `<` when shorter).
  internal static let mrzDocumentNumberLength: Int = 9

  /// MRZ date field length (`YYMMDD`).
  internal static let mrzDateLength: Int = 6

  /// Length of a three-letter ICAO country/nationality code.
  internal static let mrzCountryCodeLength: Int = 3

  /// Length of the document-type field.
  internal static let mrzDocumentTypeLength: Int = 2

  /// TD1 issuing-country start offset.
  internal static let mrzTd1CountryStart: Int = 2

  /// TD1 document-number start offset.
  internal static let mrzTd1DocStart: Int = 5

  /// TD1 document-number check-digit offset.
  internal static let mrzTd1DocCheckOffset: Int = 14

  /// TD1 optional-data-1 end offset within line 1.
  internal static let mrzTd1Optional1Start: Int = 15

  /// TD1 line-2 start offset.
  internal static let mrzTd1Line2Start: Int = 30

  /// TD1 date-of-birth start offset.
  internal static let mrzTd1BirthStart: Int = 30

  /// TD1 sex character offset.
  internal static let mrzTd1SexOffset: Int = 37

  /// TD1 date-of-expiry start offset.
  internal static let mrzTd1ExpiryStart: Int = 38

  /// TD1 nationality start offset.
  internal static let mrzTd1NationalityStart: Int = 45

  /// TD1 optional-data-2 start offset.
  internal static let mrzTd1Optional2Start: Int = 48

  /// TD1 composite check-digit offset.
  internal static let mrzTd1CompositeOffset: Int = 59

  /// TD1 line-3 (name) start offset.
  internal static let mrzTd1NameStart: Int = 60

  /// TD3 issuing-country start offset.
  internal static let mrzTd3CountryStart: Int = 2

  /// TD3 name start offset.
  internal static let mrzTd3NameStart: Int = 5

  /// TD3 line-2 start offset (document number).
  internal static let mrzTd3DocStart: Int = 44

  /// TD3 document-number check-digit offset.
  internal static let mrzTd3DocCheckOffset: Int = 53

  /// TD3 nationality start offset.
  internal static let mrzTd3NationalityStart: Int = 54

  /// TD3 date-of-birth start offset.
  internal static let mrzTd3BirthStart: Int = 57

  /// TD3 date-of-birth check-digit offset.
  internal static let mrzTd3BirthCheckOffset: Int = 63

  /// TD3 sex character offset.
  internal static let mrzTd3SexOffset: Int = 64

  /// TD3 date-of-expiry start offset.
  internal static let mrzTd3ExpiryStart: Int = 65

  /// TD3 date-of-expiry check-digit offset.
  internal static let mrzTd3ExpiryCheckOffset: Int = 71

  /// TD3 optional-data (personal number) start offset.
  internal static let mrzTd3OptionalStart: Int = 72

  /// TD3 optional-data check-digit offset.
  internal static let mrzTd3OptionalCheckOffset: Int = 86

  /// TD3 composite check-digit offset.
  internal static let mrzTd3CompositeOffset: Int = 87

  /// ICAO Doc 9303 Part 3 check-digit weights (repeating 7, 3, 1).
  internal static let mrzCheckWeights: [Int] = [7, 3, 1]

  /// ICAO Doc 9303 Part 3 check-digit modulus.
  internal static let mrzCheckModulus: Int = 10

  /// Letter value base offset (`A` = 10 through `Z` = 35).
  internal static let mrzLetterOffset: Int = 10

  /// ASCII `<` filler character.
  internal static let mrzFillerByte: UInt8 = 0x3C

  /// ASCII `0`.
  internal static let asciiDigitZero: UInt8 = 0x30

  /// ASCII `9`.
  internal static let asciiDigitNine: UInt8 = 0x39

  /// ASCII `A`.
  internal static let asciiUpperA: UInt8 = 0x41

  /// ASCII `Z`.
  internal static let asciiUpperZ: UInt8 = 0x5A

  /// ASCII `a`.
  internal static let asciiLowerA: UInt8 = 0x61

  /// ASCII `z`.
  internal static let asciiLowerZ: UInt8 = 0x7A

  /// Bit difference between ASCII lowercase and uppercase letters.
  internal static let asciiCaseDelta: UInt8 = 0x20

  /// Century base for 1800s birth dates.
  internal static let century1800: Int = 1_800

  /// Century base for 1900s dates.
  internal static let century1900: Int = 1_900

  /// Century base for 2000s dates.
  internal static let century2000: Int = 2_000

  /// Rolling two-digit year pivot for document expiry dates (80 -> 1980..2079).
  internal static let expiryCenturyPivotYear: Int = 80

  /// Exact character count of a Finnish personal identity code (HETU).
  internal static let finnishHetuLength: Int = 11

  /// Index of the century separator character inside a Finnish HETU (`DDMMYY<ZZZQ`).
  internal static let finnishHetuSeparatorIndex: Int = 6

  /// Length of the `DDMMYY` date prefix inside a Finnish HETU.
  internal static let finnishHetuDatePrefixLength: Int = 6

  /// Width of a two-digit MRZ date component (`YY`, `MM`, or `DD`).
  internal static let mrzDatePartLength: Int = 2

  /// ICAO issuing-state code for Finland.
  internal static let finlandCountryCode = "FIN"

  /// EF.SOD template tag (`[APPLICATION 23]`).
  internal static let securityObjectTag: UInt8 = 0x77

  /// `id-ldsSecurityObject` (ICAO Doc 9303 Part 10 section 4.6.2.1).
  internal static let ldsSecurityObjectOid = "2.23.136.1.1.1"

  // MARK: SecurityInfos OIDs (BSI TR-03110-3 section A.1)

  /// `bsi-de protocols smartcard` prefix every TR-03110 protocol OID shares.
  internal static let protocolOidPrefix: [UInt8] = [0x04, 0x00, 0x7F, 0x00, 0x07, 0x02, 0x02]

  /// The arc after the prefix naming `id-PK`.
  internal static let publicKeyArc: UInt8 = 0x01

  /// The arc after the prefix naming `id-TA`.
  internal static let terminalAuthenticationArc: UInt8 = 0x02

  /// The arc after the prefix naming `id-CA`.
  internal static let chipAuthenticationArc: UInt8 = 0x03

  /// `id-CA-DH-*` key-agreement arc.
  internal static let chipAuthenticationDhArc: UInt8 = 0x01

  /// `id-CA-ECDH-*` key-agreement arc.
  internal static let chipAuthenticationEcdhArc: UInt8 = 0x02

  /// Cipher arcs under `id-CA-DH` and `id-CA-ECDH`.
  internal static let chipAuthenticationCipher3Des: UInt8 = 0x01
  internal static let chipAuthenticationCipherAes128: UInt8 = 0x02
  internal static let chipAuthenticationCipherAes192: UInt8 = 0x03
  internal static let chipAuthenticationCipherAes256: UInt8 = 0x04

  /// `id-PK-ECDH` content bytes.
  internal static let publicKeyEcdhOid: [UInt8] = protocolOidPrefix + [publicKeyArc, 0x02]

  /// `id-CA-ECDH-AES-CBC-CMAC-256` content bytes.
  internal static let chipAuthenticationEcdhAes256Oid: [UInt8] =
    protocolOidPrefix + [
      chipAuthenticationArc, chipAuthenticationEcdhArc, chipAuthenticationCipherAes256,
    ]

  /// Readable name of the one supported Chip Authentication suite.
  internal static let chipAuthenticationEcdhAes256Label = "id-CA-ECDH-AES-CBC-CMAC-256"

  /// Least-significant-bit mask checking that an RSA modulus is odd.
  internal static let rsaOddModulusBitMask: UInt8 = 0x01

  /// Minimum RSA public exponent (3; RFC 8017).
  internal static let rsaMinimumExponent: UInt64 = 3

  /// Minimum RSA modulus size in bytes for Active Authentication (1024 bits).
  internal static let rsaMinimumModulusByteCount: Int = 128

  /// Maximum RSA modulus size in bytes for Active Authentication (4096 bits).
  internal static let rsaMaximumModulusByteCount: Int = 512

  /// `id-ecPublicKey` content bytes (RFC 5480 section 2.1.1).
  internal static let ecPublicKeyOid: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]

  /// `rsaEncryption` content bytes (RFC 8017 appendix A.1).
  internal static let rsaEncryptionOid: [UInt8] = [
    0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
  ]

  /// Explicit `ECParameters.version` value `ecpVer1` (SEC 1 section C.2).
  internal static let explicitCurveVersion: UInt8 = 0x01

  // MARK: Chip Authentication (BSI TR-03110-3 Annex B.11.1)

  /// MSE:Set AT P1 for Chip Authentication ("set for computation").
  internal static let chipAuthenticationMseP1: UInt8 = 0x41

  /// Cryptographic mechanism OID tag and ephemeral public key tag.
  internal static let mechanismOrKeyTag: UInt8 = 0x80

  /// Private key reference tag carrying the DG14 `keyId`.
  internal static let chipAuthenticationKeyIdTag: UInt8 = 0x84

  /// Bytes the post-rekey verification probe reads from EF.DG1.
  internal static let chipAuthenticationProbeLength: Int = 4

  // MARK: Active Authentication (ICAO Doc 9303 Part 11 section 6.1)

  /// INTERNAL AUTHENTICATE instruction.
  internal static let insInternalAuthenticate: UInt8 = 0x88

  /// Length of the terminal's Active Authentication challenge.
  internal static let activeAuthenticationChallengeLength: Int = 8

  /// ISO/IEC 9796-2 DS1 recovered-message leading byte.
  internal static let iso9796LeadingByte: UInt8 = 0x6A

  /// ISO/IEC 9796-2 DS1 implicit trailer naming SHA-1.
  internal static let iso9796ImplicitSha1Trailer: UInt8 = 0xBC

  /// ISO/IEC 9796-2 DS1 explicit trailer terminator (`HFI || CC`).
  internal static let iso9796ExplicitTrailerEnd: UInt8 = 0xCC

  /// ISO/IEC 10118-3 hash-function identifier for SHA-256.
  internal static let hashIdentifierSha256: UInt8 = 0x34

  /// ISO/IEC 10118-3 hash-function identifier for SHA-384.
  internal static let hashIdentifierSha384: UInt8 = 0x36

  /// ISO/IEC 10118-3 hash-function identifier for SHA-512.
  internal static let hashIdentifierSha512: UInt8 = 0x35

  // MARK: Status words

  /// `6A86` "incorrect parameters P1-P2": EstEID 2025 answers SELECT eMRTD
  /// with it right after PACE when the card has no eMRTD application.
  internal static let swIncorrectParameters: UInt16 = 0x6A86

  // MARK: Image magic

  /// JPEG start-of-image marker.
  internal static let jpegMagic: [UInt8] = [0xFF, 0xD8, 0xFF]

  /// JPEG 2000 codestream marker.
  internal static let jpeg2000CodestreamMagic: [UInt8] = [0xFF, 0x4F, 0xFF, 0x51]

  /// JPEG 2000 file-format signature box.
  internal static let jpeg2000FileMagic: [UInt8] = [
    0x00, 0x00, 0x00, 0x0C, 0x6A, 0x50, 0x20, 0x20,
  ]
}
