// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// Parsing and hashing helpers for `CadesArchiveTimestamp`.
extension CadesArchiveTimestamp {
  private struct HashList {
    let items: [Data]
  }

  /// Extracts the sole `ats-hash-index-v3` attribute value from a timestamp token's
  /// unsigned attributes; nil if absent, repeated, or malformed.
  internal static func soleAtsHashIndexV3(in token: Data) -> Data? {
    guard
      let signedData = CmsSignedData(in: token),
      let signerElement = signedData.soleSignerInfoElement(in: token),
      let fields = CmsSignedData.signerFields(of: signerElement, in: token),
      let unsigned = fields.unsignedAttributes
    else {
      return nil
    }
    let indexOid = DerEncoder.objectIdentifier(SignOids.atsHashIndexV3)
    var found: [Data] = []
    var reader = DerReader(token, within: unsigned)
    while let attribute = reader.next() {
      var parts = DerReader(token, within: attribute)
      guard
        attribute.tag == DerValues.tagSequence,
        let typeElement = parts.next(),
        typeElement.tag == DerValues.tagObjectIdentifier,
        let valuesElement = parts.next(),
        valuesElement.tag == DerValues.tagSet,
        parts.isAtEnd
      else { continue }
      guard parts.data(of: typeElement) == indexOid else { continue }
      found.append(contentsOf: Self.attributeValues(in: token, valuesElement: valuesElement))
    }
    return found.count == 1 ? found.first : nil
  }

  /// Parses one DER `ATSHashIndexV3` sequence (EN 319 122-1 clause 5.5.2).
  internal static func parseHashIndex(_ der: Data) -> HashIndex? {
    var outer = DerReader(der)
    guard
      let sequence = outer.next(),
      sequence.tag == DerValues.tagSequence,
      outer.isAtEnd
    else {
      return nil
    }
    var fields = DerReader(der, within: sequence)
    guard
      let algorithmElement = fields.next(),
      algorithmElement.tag == DerValues.tagSequence,
      let algorithm = CmsSignerVerification.Digest(
        algorithmIdentifier: fields.data(of: algorithmElement)),
      let certsElement = fields.next(),
      let revElement = fields.next(),
      let attrsElement = fields.next(),
      fields.isAtEnd,
      let certs = Self.parseHashList(der, element: certsElement, length: algorithm.byteCount),
      let revocations = Self.parseHashList(der, element: revElement, length: algorithm.byteCount),
      let attrs = Self.parseHashList(der, element: attrsElement, length: algorithm.byteCount)
    else {
      return nil
    }
    return HashIndex(
      algorithm: algorithm,
      certificates: certs.items,
      revocations: revocations.items,
      unsignedAttributes: attrs.items
    )
  }

  /// Maps `digest(CertificateChoices TLV)` to raw certificate DER bytes.
  internal static func certificateHashMap(
    in cms: Data,
    signedData: CmsSignedData,
    algorithm: CmsSignerVerification.Digest
  ) -> [Data: Data] {
    guard let set = signedData.certificates else { return [:] }
    var map: [Data: Data] = [:]
    var reader = DerReader(cms, within: set)
    while let element = reader.next() {
      guard element.tag == DerValues.tagSequence else { continue }
      let raw = reader.data(of: element)
      map[algorithm.hash(raw)] = raw
    }
    return map
  }

  /// Maps `digest(RevocationInfoChoice TLV)` to the decoded CRL or OCSP response.
  internal static func revocationHashMap(
    in cms: Data,
    signedData: CmsSignedData,
    algorithm: CmsSignerVerification.Digest
  ) -> [Data: RevocationEntry] {
    guard let choices = signedData.revocationChoices else { return [:] }
    let ocspOid = DerEncoder.objectIdentifier(SignOids.otherRevocationInfoOcspResponse)
    var map: [Data: RevocationEntry] = [:]
    var reader = DerReader(cms, within: choices)
    while let element = reader.next() {
      let raw = reader.data(of: element)
      let digest = algorithm.hash(raw)
      switch element.tag {
      case DerValues.tagSequence:
        map[digest] = .crl(raw)

      case DerValues.tagContext1Constructed:
        var other = DerReader(cms, within: element)
        if let format = other.next(),
          other.data(of: format) == ocspOid,
          let response = other.next(),
          response.tag == DerValues.tagSequence,
          other.isAtEnd
        {
          map[digest] = .ocsp(other.data(of: response))
        } else {
          map[digest] = .other
        }

      default:
        map[digest] = .other
      }
    }
    return map
  }

  /// Hashes `attrType TLV || attrValue TLV` for every unsigned attribute value.
  internal static func unsignedAttributeHashSet(
    in cms: Data,
    unsigned: DerReader.Element?,
    algorithm: CmsSignerVerification.Digest
  ) -> Set<Data> {
    guard let unsigned else { return [] }
    var hashes: Set<Data> = []
    var reader = DerReader(cms, within: unsigned)
    while let attribute = reader.next() {
      var parts = DerReader(cms, within: attribute)
      guard
        attribute.tag == DerValues.tagSequence,
        let typeElement = parts.next(),
        typeElement.tag == DerValues.tagObjectIdentifier,
        let valuesElement = parts.next(),
        valuesElement.tag == DerValues.tagSet,
        parts.isAtEnd
      else { continue }
      let typeBytes = parts.data(of: typeElement)
      for value in Self.attributeValues(in: cms, valuesElement: valuesElement) {
        var combined = Data(capacity: typeBytes.count + value.count)
        combined.append(typeBytes)
        combined.append(value)
        hashes.insert(algorithm.hash(combined))
      }
    }
    return hashes
  }

  /// Extracts every raw DER value from an attribute's `SET OF AttributeValue`.
  internal static func attributeValues(
    in data: Data,
    valuesElement: DerReader.Element
  ) -> [Data] {
    var values: [Data] = []
    var reader = DerReader(data, within: valuesElement)
    while let item = reader.next() {
      values.append(reader.data(of: item))
    }
    return values
  }

  /// Parses one `SEQUENCE OF OCTET STRING` whose entries each have `length` bytes.
  private static func parseHashList(
    _ der: Data,
    element: DerReader.Element,
    length: Int
  ) -> HashList? {
    guard element.tag == DerValues.tagSequence else { return nil }
    var reader = DerReader(der, within: element)
    var hashes: [Data] = []
    while let item = reader.next() {
      guard
        hashes.count < Self.maximumHashIndexEntries,
        item.tag == DerValues.tagOctetString
      else { return nil }
      let digest = reader.contentData(of: item)
      guard digest.count == length else { return nil }
      hashes.append(digest)
    }
    return reader.isAtEnd ? HashList(items: hashes) : nil
  }
}
