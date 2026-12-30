// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Parsed `EF.DG14` (`SecurityInfos`) entries and Chip Authentication suite
/// pairing (BSI TR-03110-3 sections A.1.1.2 and A.1.1.3).
///
/// Multi-key cards such as FINEID Gemalto S4-1 v3.1 publish multiple
/// `id-PK-ECDH` public keys paired to their respective
/// `ChipAuthenticationInfo` entries by optional `keyId`. Picking the first key
/// without matching `keyId` selects the wrong curve/suite (e.g. 256-bit 3DES
/// instead of Brainpool P-384 AES-256).
public enum TravelDocumentSecurityInfos {
  /// One `SecurityInfo` entry recognized from `EF.DG14`.
  public enum Entry: Equatable, Sendable {
    /// Chip Authentication protocol info (`id-CA-*`).
    case chipAuthenticationInfo(
      protocolLabel: String,
      oid: Data,
      version: UInt32?,
      keyIdentifier: UInt32?
    )

    /// Chip Authentication public key info (`id-PK-*`).
    case chipAuthenticationPublicKeyInfo(
      oid: Data,
      publicKey: ChipAuthenticationPublicKey,
      keyIdentifier: UInt32?
    )

    /// Unrecognized `SecurityInfo` OID kept for diagnostics.
    case other(oid: Data)

    /// Terminal Authentication protocol info (`id-TA-*`).
    case terminalAuthenticationInfo(oid: Data)
  }

  /// Selected `id-CA-ECDH-AES-CBC-CMAC-256` protocol and matching public key
  /// paired by optional `keyId`.
  public struct ChipAuthenticationInputs: Equatable, Sendable {
    /// Protocol OID content bytes (`id-CA-ECDH-AES-CBC-CMAC-256`).
    public let protocolOid: Data

    /// Readable protocol name.
    public let protocolLabel: String

    /// Octet-aligned uncompressed EC public point (`Q_PICC`).
    public let publicKeyPoint: Data

    /// Optional `keyId` linking protocol and key in `MSE:Set AT` (`84h`).
    public let keyIdentifier: UInt32?
  }

  /// Parses `EF.DG14` (`[APPLICATION 14]` wrapping `SET OF SecurityInfo`),
  /// skipping malformed entries while preserving recognized ones.
  ///
  /// Throws ``DerTlvRecord/Malformed`` when the outer tag is not `6Eh`, the
  /// inner element is not a `SET`, or trailing bytes remain.
  public static func parse(dataGroup14 bytes: Data) throws -> [Entry] {
    var outer = DerReader(bytes)
    guard
      let envelope = outer.next(),
      envelope.tag == TravelDocumentValues.dataGroup14Tag,
      outer.isAtEnd
    else {
      throw DerTlvRecord.Malformed()
    }
    var inner = DerReader(bytes, within: envelope)
    guard
      let setElement = inner.next(),
      setElement.tag == DerValues.tagSet,
      inner.isAtEnd
    else {
      throw DerTlvRecord.Malformed()
    }
    var setReader = DerReader(bytes, within: setElement)
    var entries: [Entry] = []
    while let item = setReader.next() {
      guard item.tag == DerValues.tagSequence else { continue }
      if let entry = try? classifyEntry(in: bytes, sequence: item) {
        entries.append(entry)
      }
    }
    guard setReader.isAtEnd else { throw DerTlvRecord.Malformed() }
    return entries
  }

  /// Selects the supported `id-CA-ECDH-AES-CBC-CMAC-256` protocol entry and
  /// its matching `id-PK-ECDH` public key paired by optional `keyIdentifier`.
  public static func pickChipAuthenticationAes256(
    from entries: [Entry]
  ) -> ChipAuthenticationInputs? {
    let keys = publicKeys(in: entries)
    for entry in entries {
      guard case .chipAuthenticationInfo(_, let oid, let version, let keyID) = entry,
        version == TravelDocumentValues.chipAuthenticationVersion,
        oid == TravelDocumentValues.supportedChipProtocol.content,
        let label = chipAuthenticationLabel(TravelDocumentValues.supportedChipProtocol),
        let key = keys[keyID], key.algorithmOid == SignOids.ecPublicKey.content
      else { continue }
      return ChipAuthenticationInputs(
        protocolOid: oid, protocolLabel: label,
        publicKeyPoint: key.publicKeyBits, keyIdentifier: keyID)
    }
    return nil
  }

  /// BSI TR-03110-3 A.1.1.2 requires identifiers when several keys exist.
  ///
  /// A repeated identifier cannot select one particular key.
  private static func publicKeys(in entries: [Entry]) -> [UInt32?: ChipAuthenticationPublicKey] {
    var keys: [UInt32?: ChipAuthenticationPublicKey] = [:]
    var identifiers: Set<UInt32?> = []
    for entry in entries {
      guard case .chipAuthenticationPublicKeyInfo(let oid, let key, let identifier) = entry
      else { continue }
      guard identifiers.insert(identifier).inserted else {
        keys.removeValue(forKey: identifier)
        continue
      }
      if oid == TravelDocumentValues.ecdhPublicKey.content {
        keys[identifier] = key
      }
    }
    if identifiers.count > 1 { keys.removeValue(forKey: nil) }
    return keys
  }

  private static func classifyEntry(in bytes: Data, sequence: DerReader.Element) throws -> Entry? {
    var reader = DerReader(bytes, within: sequence)
    guard let field = reader.next(), field.tag == DerValues.tagObjectIdentifier else { return nil }
    let oid = reader.contentData(of: field)
    guard let identifier = DerObjectIdentifier(content: oid) else {
      return DerObjectIdentifier.hasCanonicalArcs(oid) ? .other(oid: oid) : nil
    }

    if let label = chipAuthenticationLabel(identifier) {
      guard let version = readUnsigned32(from: &reader) else { return nil }
      let keyID = try optionalKeyIdentifier(from: &reader)
      return .chipAuthenticationInfo(
        protocolLabel: label, oid: oid, version: version, keyIdentifier: keyID)
    }
    if let algorithm = publicKeyAlgorithm(for: identifier) {
      guard let spki = reader.next(), spki.tag == DerValues.tagSequence,
        let key = ChipAuthenticationPublicKey(
          subjectPublicKeyInfoContent: reader.contentData(of: spki)),
        key.algorithmOid == algorithm.content
      else { return nil }
      return .chipAuthenticationPublicKeyInfo(
        oid: oid, publicKey: key, keyIdentifier: try optionalKeyIdentifier(from: &reader))
    }
    if identifier.suffix(after: TravelDocumentValues.terminalAuthentication) != nil {
      return .terminalAuthenticationInfo(oid: oid)
    }
    return .other(oid: oid)
  }

  private static func publicKeyAlgorithm(for identifier: DerObjectIdentifier)
    -> DerObjectIdentifier?
  {
    switch identifier {
    case TravelDocumentValues.ecdhPublicKey:
      SignOids.ecPublicKey
    case TravelDocumentValues.dhPublicKey:
      TravelDocumentValues.dhPublicNumber
    default:
      nil
    }
  }

  private static func chipAuthenticationLabel(_ identifier: DerObjectIdentifier) -> String? {
    guard var arcs = identifier.suffix(after: TravelDocumentValues.chipAuthentication),
      let agreement = arcs.popFirst().flatMap(TravelDocumentValues.Agreement.init(rawValue:)),
      let cipher = arcs.popFirst().flatMap(CardAccessValues.Cipher.init(rawValue:)),
      arcs.isEmpty
    else { return nil }
    return "id-CA-" + agreement.name + "-" + cipher.name
  }

  /// An absent keyId is valid.
  ///
  /// Invalid, out-of-range or extra fields invalidate the entry instead of selecting the anonymous key.
  private static func optionalKeyIdentifier(from reader: inout DerReader) throws -> UInt32? {
    if reader.isAtEnd { return nil }
    guard let value = readUnsigned32(from: &reader), reader.isAtEnd else {
      throw DerTlvRecord.Malformed()
    }
    return value
  }

  private static func readUnsigned32(from reader: inout DerReader) -> UInt32? {
    guard let element = reader.next(), element.tag == DerValues.tagInteger,
      let integer = SecurityInfoInteger(content: reader.contentData(of: element)),
      let value = integer.nonnegative
    else { return nil }
    return UInt32(exactly: value)
  }
}
