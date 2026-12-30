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
    guard let identifier = DerObjectIdentifier(content: oidBytes) else { return nil }
    let bits = Data(bitString.dropFirst(DerValues.bitStringPrefixByteCount))
    if identifier == TravelDocumentValues.dhPublicNumber {
      guard let parameters, parameters.tag == DerValues.tagSequence,
        Self.isValidDh(parameters: algorithmReader.contentData(of: parameters), key: bits)
      else { return nil }
    }
    if identifier == SignOids.ecPublicKey {
      guard let parameters, Self.isValidCurve(parameters, in: algorithmReader) else { return nil }
    }
    self.algorithmOid = oidBytes
    self.publicKeyBits = bits
  }

  /// X9.42 SubjectPublicKeyInfo (RFC 3279 section 2.3.3) contains
  /// DHPublicKey and DomainParameters p, g, q, optional j and validation.
  private static func isValidDh(parameters: Data, key: Data) -> Bool {
    var value = DerReader(key)
    var fields = DerReader(parameters)
    guard readPositive(&value), value.isAtEnd, readPositive(&fields),
      readPositive(&fields), readPositive(&fields)
    else { return false }
    if fields.isAtEnd { return true }
    var optional = fields
    if readPositive(&optional) { fields = optional }
    if fields.isAtEnd { return true }
    guard let validation = fields.next(), validation.tag == DerValues.tagSequence,
      fields.isAtEnd
    else { return false }
    var pair = DerReader(parameters, within: validation)
    guard let seed = pair.next(), seed.tag == DerValues.tagBitString, !seed.content.isEmpty,
      let counter = pair.next(), counter.tag == DerValues.tagInteger, pair.isAtEnd
    else { return false }
    return SecurityInfoInteger(content: pair.contentData(of: counter))?.nonnegative != nil
  }

  private static func readPositive(_ fields: inout DerReader) -> Bool {
    guard let field = fields.next(), field.tag == DerValues.tagInteger else { return false }
    let bytes = fields.contentData(of: field)
    guard let first = bytes.first, first & DerValues.signBitMask == 0,
      SecurityInfoInteger(content: bytes) != nil
    else { return false }
    return first != 0 || bytes.count > 1
  }

  /// A named curve OID, or explicit `ECParameters`.
  private static func isValidCurve(_ parameters: DerReader.Element, in reader: DerReader) -> Bool {
    switch parameters.tag {
    case DerValues.tagObjectIdentifier:
      return DerObjectIdentifier(content: reader.contentData(of: parameters)) != nil

    case DerValues.tagSequence:
      return isValidExplicitCurve(DerReader(reader.contentData(of: parameters)))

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
