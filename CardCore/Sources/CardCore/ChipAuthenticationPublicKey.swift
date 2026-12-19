// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A validated Chip Authentication public key from an EF.DG14
/// `ChipAuthenticationPublicKeyInfo` (BSI TR-03110-3 section A.1.1.3).
///
/// Unlike a PKIX certificate key (RFC 5480 section 2.1.1), a Chip
/// Authentication key commonly names its curve with explicit
/// `ECParameters` rather than a `namedCurve` OID; FINEID citizen cards do.
/// Both forms are accepted here, each checked for its own shape. A parser
/// that took only the PKIX form dropped the key and reported "no supported
/// protocol" on cards whose Chip Authentication works.
public struct ChipAuthenticationPublicKey: Equatable, Sendable {
  /// The `AlgorithmIdentifier.algorithm` OID content bytes.
  public let algorithmOid: Data

  /// The `subjectPublicKey` payload with its zero unused-bits octet
  /// stripped: for an EC key, the SEC 1 point.
  public let publicKeyBits: Data

  /// Validates one `SubjectPublicKeyInfo` SEQUENCE's content bytes.
  ///
  /// Nil for anything but `SEQUENCE { AlgorithmIdentifier, BIT STRING }`
  /// with an octet-aligned non-empty key, or an `id-ecPublicKey` whose
  /// parameters are neither a curve OID nor well-formed explicit
  /// `ECParameters`.
  internal init?(subjectPublicKeyInfoContent content: Data) {
    var reader = DerReader(content)
    guard
      let algorithm = reader.next(), algorithm.tag == DerValues.tagSequence,
      let keyBits = reader.next(), keyBits.tag == DerValues.tagBitString,
      reader.isAtEnd
    else {
      return nil
    }
    let bitString = reader.contentData(of: keyBits)
    guard
      bitString.count > DerValues.bitStringPrefixByteCount,
      bitString.first == DerValues.bitStringNoUnusedBits
    else {
      return nil
    }
    var algorithmReader = DerReader(content, within: algorithm)
    guard
      let oid = algorithmReader.next(), oid.tag == DerValues.tagObjectIdentifier,
      !oid.content.isEmpty
    else {
      return nil
    }
    let parameters = algorithmReader.next()
    guard algorithmReader.isAtEnd else { return nil }
    let oidBytes = algorithmReader.contentData(of: oid)
    if oidBytes == Data(TravelDocumentValues.ecPublicKeyOid) {
      guard let parameters, Self.isValidCurve(parameters, in: content) else { return nil }
    }
    self.algorithmOid = oidBytes
    self.publicKeyBits = Data(bitString.dropFirst(DerValues.bitStringPrefixByteCount))
  }

  /// A named curve OID, or explicit `ECParameters`.
  private static func isValidCurve(_ parameters: DerReader.Element, in content: Data) -> Bool {
    switch parameters.tag {
    case DerValues.tagObjectIdentifier:
      return !parameters.content.isEmpty

    case DerValues.tagSequence:
      return isValidExplicitCurve(DerReader(content, within: parameters))

    default:
      return false
    }
  }

  /// `SEQUENCE { version INTEGER (1), fieldID SEQUENCE, curve SEQUENCE,
  /// base OCTET STRING, order INTEGER, cofactor INTEGER OPTIONAL }`
  /// (SEC 1 section C.2; BSI TR-03110-3 section A.1.1.3).
  private static func isValidExplicitCurve(_ fields: DerReader) -> Bool {
    var fields = fields
    guard
      let version = fields.next(), version.tag == DerValues.tagInteger,
      fields.contentData(of: version) == Data([TravelDocumentValues.explicitCurveVersion]),
      let field = fields.next(), field.tag == DerValues.tagSequence,
      let curve = fields.next(), curve.tag == DerValues.tagSequence,
      let base = fields.next(), base.tag == DerValues.tagOctetString, !base.content.isEmpty,
      let order = fields.next(), order.tag == DerValues.tagInteger, !order.content.isEmpty
    else {
      return false
    }
    if fields.isAtEnd { return true }
    guard
      let cofactor = fields.next(), cofactor.tag == DerValues.tagInteger,
      !cofactor.content.isEmpty
    else {
      return false
    }
    return fields.isAtEnd
  }
}
