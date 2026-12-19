// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Structural ICAO Doc 9303 Part 10 `EF.SOD` (`[APPLICATION 23]`) and
/// `LDSSecurityObject` parser.
///
/// Extracts the sorted data-group inventory and per-group hashes from
/// `LDSSecurityObject` without restricting `SignerInfo` algorithms (real
/// eMRTD `EF.SOD` files commonly use `RSASSA-PSS` or Brainpool ECDSA).
public struct SecurityObjectFile: Equatable, Sendable {
  /// Digest algorithm named by `LDSSecurityObject.hashAlgorithm`.
  public enum DigestAlgorithm: Equatable, Sendable {
    /// SHA-256 (`2.16.840.1.101.3.4.2.1`).
    case sha256
    /// SHA-384 (`2.16.840.1.101.3.4.2.2`).
    case sha384
    /// SHA-512 (`2.16.840.1.101.3.4.2.3`).
    case sha512

    /// Expected digest length in bytes.
    public var byteCount: Int {
      switch self {
      case .sha256:
        SHA256.byteCount

      case .sha384:
        SHA384.byteCount

      case .sha512:
        SHA512.byteCount
      }
    }

    internal init?(oidBytes: Data) {
      if oidBytes == Self.content(of: SignOids.sha256) {
        self = .sha256
      } else if oidBytes == Self.content(of: SignOids.sha384) {
        self = .sha384
      } else if oidBytes == Self.content(of: SignOids.sha512) {
        self = .sha512
      } else {
        return nil
      }
    }

    private static func content(of dotted: String) -> Data {
      let encoded = DerEncoder.objectIdentifier(dotted)
      var reader = DerReader(encoded)
      guard let element = reader.next() else { return Data() }
      return reader.contentData(of: element)
    }
  }

  /// One `(DataGroupNumber, hash)` entry from `LDSSecurityObject.dataGroupHashValues`.
  public struct DataGroupHash: Equatable, Sendable {
    /// Data group identifier (`1...16`).
    public let number: DataGroupNumber

    /// Digest bytes matching `hashAlgorithm`.
    public let hash: Data
  }

  /// Hash algorithm declared in `LDSSecurityObject`.
  public let hashAlgorithm: DigestAlgorithm

  /// Per-data-group hash entries, sorted ascending by ``DataGroupNumber``.
  public let dataGroupHashes: [DataGroupHash]

  /// Sorted data-group inventory derived from ``dataGroupHashes``.
  public var inventory: DataGroupInventory {
    DataGroupInventory(dataGroups: dataGroupHashes.map(\.number))
  }

  /// Parses an `EF.SOD` wire encoding (`[APPLICATION 23]` wrapped `ContentInfo`,
  /// plain `ContentInfo`, or bare `SignedData`) and its attached
  /// `LDSSecurityObject`.
  public init?(bytes: Data) {
    guard
      let ldsBytes = Self.extractLdsSecurityObject(from: bytes),
      let parsed = Self.parseLdsSecurityObject(ldsBytes)
    else {
      return nil
    }
    self = parsed
  }

  private init(hashAlgorithm: DigestAlgorithm, dataGroupHashes: [DataGroupHash]) {
    self.hashAlgorithm = hashAlgorithm
    self.dataGroupHashes = dataGroupHashes
  }

  private static func extractLdsSecurityObject(from bytes: Data) -> Data? {
    var outer = DerReader(bytes)
    guard let first = outer.next(), outer.isAtEnd else { return nil }
    let signedDataContent: Data
    switch first.tag {
    case TravelDocumentValues.securityObjectTag:
      let inner = outer.contentData(of: first)
      guard let content = unwrapContentInfo(inner) else { return nil }
      signedDataContent = content

    case DerValues.tagSequence:
      var peek = DerReader(bytes, within: first)
      guard let head = peek.next() else { return nil }
      if head.tag == DerValues.tagObjectIdentifier {
        guard let content = unwrapContentInfo(bytes) else { return nil }
        signedDataContent = content
      } else {
        signedDataContent = outer.contentData(of: first)
      }

    default:
      return nil
    }
    return extractAttachedContent(fromSignedDataBody: signedDataContent)
  }

  private static func unwrapContentInfo(_ data: Data) -> Data? {
    var outer = DerReader(data)
    guard let sequence = outer.next(), sequence.tag == DerValues.tagSequence, outer.isAtEnd else {
      return nil
    }
    var children = DerReader(data, within: sequence)
    guard
      let oid = children.next(),
      oid.tag == DerValues.tagObjectIdentifier,
      children.data(of: oid) == DerEncoder.objectIdentifier(SignOids.signedData),
      let explicit = children.next(),
      explicit.tag == DerValues.tagContext0Constructed,
      children.isAtEnd
    else {
      return nil
    }
    var wrapped = DerReader(data, within: explicit)
    guard
      let signedData = wrapped.next(),
      signedData.tag == DerValues.tagSequence,
      wrapped.isAtEnd
    else {
      return nil
    }
    return wrapped.contentData(of: signedData)
  }

  private static func extractAttachedContent(fromSignedDataBody body: Data) -> Data? {
    var reader = DerReader(body)
    guard
      let version = reader.next(), version.tag == DerValues.tagInteger,
      let digestAlgs = reader.next(), digestAlgs.tag == DerValues.tagSet,
      let encap = reader.next(), encap.tag == DerValues.tagSequence,
      let octets = parseEncapsulatedLdsOctets(encap, in: body),
      verifyTrailingSignedDataSections(of: &reader)
    else {
      return nil
    }
    return octets
  }

  private static func parseEncapsulatedLdsOctets(
    _ encap: DerReader.Element,
    in body: Data
  ) -> Data? {
    var encapReader = DerReader(body, within: encap)
    guard
      let contentType = encapReader.next(),
      contentType.tag == DerValues.tagObjectIdentifier,
      encapReader.data(of: contentType)
        == DerEncoder.objectIdentifier(TravelDocumentValues.ldsSecurityObjectOid),
      let explicit = encapReader.next(),
      explicit.tag == DerValues.tagContext0Constructed,
      encapReader.isAtEnd
    else {
      return nil
    }
    var wrapped = DerReader(body, within: explicit)
    guard
      let octets = wrapped.next(),
      octets.tag == DerValues.tagOctetString,
      wrapped.isAtEnd
    else {
      return nil
    }
    return wrapped.contentData(of: octets)
  }

  private static func verifyTrailingSignedDataSections(of reader: inout DerReader) -> Bool {
    var sawCertificates = false
    var sawCrls = false
    var sawSignerInfos = false
    while let element = reader.next() {
      if element.tag == DerValues.tagContext0Constructed,
        !sawCertificates,
        !sawCrls,
        !sawSignerInfos
      {
        sawCertificates = true
      } else if element.tag == DerValues.tagContext1Constructed,
        !sawCrls,
        !sawSignerInfos
      {
        sawCrls = true
      } else if element.tag == DerValues.tagSet, !sawSignerInfos {
        sawSignerInfos = true
      } else {
        return false
      }
    }
    return sawSignerInfos && reader.isAtEnd
  }

  private static func parseLdsSecurityObject(_ der: Data) -> Self? {
    var outer = DerReader(der)
    guard let sequence = outer.next(), sequence.tag == DerValues.tagSequence, outer.isAtEnd else {
      return nil
    }
    var fields = DerReader(der, within: sequence)
    guard
      let version = fields.next(), version.tag == DerValues.tagInteger,
      let algElement = fields.next(), algElement.tag == DerValues.tagSequence,
      let hashesElement = fields.next(), hashesElement.tag == DerValues.tagSequence
    else {
      return nil
    }
    if let versionInfo = fields.next() {
      guard versionInfo.tag == DerValues.tagSequence, fields.isAtEnd else { return nil }
    }
    guard fields.isAtEnd else { return nil }
    guard
      let parsedAlgorithm = parseDigestAlgorithm(algElement, in: der),
      let entries = try? parseDataGroupHashes(
        hashesElement,
        in: der,
        expectedDigestLength: parsedAlgorithm.byteCount
      )
    else {
      return nil
    }
    return Self(
      hashAlgorithm: parsedAlgorithm,
      dataGroupHashes: entries.sorted { lhs, rhs in lhs.number < rhs.number }
    )
  }

  private static func parseDigestAlgorithm(
    _ element: DerReader.Element,
    in der: Data
  ) -> DigestAlgorithm? {
    var reader = DerReader(der, within: element)
    guard
      let oid = reader.next(),
      oid.tag == DerValues.tagObjectIdentifier
    else {
      return nil
    }
    _ = reader.next()
    guard reader.isAtEnd else { return nil }
    return DigestAlgorithm(oidBytes: reader.contentData(of: oid))
  }

  private static func parseDataGroupHashes(
    _ element: DerReader.Element,
    in der: Data,
    expectedDigestLength: Int
  ) throws -> [DataGroupHash] {
    var listReader = DerReader(der, within: element)
    var seen: Set<DataGroupNumber> = []
    var entries: [DataGroupHash] = []
    while let entryElement = listReader.next() {
      guard entryElement.tag == DerValues.tagSequence else { throw DerTlvRecord.Malformed() }
      var entryReader = DerReader(der, within: entryElement)
      guard
        let numberElement = entryReader.next(),
        numberElement.tag == DerValues.tagInteger,
        numberElement.content.count == 1,
        let rawNumber = entryReader.contentData(of: numberElement).first,
        let number = DataGroupNumber(rawValue: Int(rawNumber)),
        seen.insert(number).inserted,
        let hashElement = entryReader.next(),
        hashElement.tag == DerValues.tagOctetString,
        entryReader.isAtEnd
      else {
        throw DerTlvRecord.Malformed()
      }
      let hash = entryReader.contentData(of: hashElement)
      guard hash.count == expectedDigestLength else { throw DerTlvRecord.Malformed() }
      entries.append(DataGroupHash(number: number, hash: hash))
    }
    guard listReader.isAtEnd else { throw DerTlvRecord.Malformed() }
    return entries
  }
}
