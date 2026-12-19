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

  private static let chipAuthenticationLabels: [UInt16: String] = [
    pairKey(
      TravelDocumentValues.chipAuthenticationDhArc,
      TravelDocumentValues.chipAuthenticationCipher3Des
    ): "id-CA-DH-3DES-CBC-CBC",
    pairKey(
      TravelDocumentValues.chipAuthenticationDhArc,
      TravelDocumentValues.chipAuthenticationCipherAes128
    ): "id-CA-DH-AES-CBC-CMAC-128",
    pairKey(
      TravelDocumentValues.chipAuthenticationDhArc,
      TravelDocumentValues.chipAuthenticationCipherAes192
    ): "id-CA-DH-AES-CBC-CMAC-192",
    pairKey(
      TravelDocumentValues.chipAuthenticationDhArc,
      TravelDocumentValues.chipAuthenticationCipherAes256
    ): "id-CA-DH-AES-CBC-CMAC-256",
    pairKey(
      TravelDocumentValues.chipAuthenticationEcdhArc,
      TravelDocumentValues.chipAuthenticationCipher3Des
    ): "id-CA-ECDH-3DES-CBC-CBC",
    pairKey(
      TravelDocumentValues.chipAuthenticationEcdhArc,
      TravelDocumentValues.chipAuthenticationCipherAes128
    ): "id-CA-ECDH-AES-CBC-CMAC-128",
    pairKey(
      TravelDocumentValues.chipAuthenticationEcdhArc,
      TravelDocumentValues.chipAuthenticationCipherAes192
    ): "id-CA-ECDH-AES-CBC-CMAC-192",
    pairKey(
      TravelDocumentValues.chipAuthenticationEcdhArc,
      TravelDocumentValues.chipAuthenticationCipherAes256
    ): TravelDocumentValues.chipAuthenticationEcdhAes256Label,
  ]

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
      if let entry = classifyEntry(in: bytes, sequence: item) {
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
    let expectedKeyOid = Data(TravelDocumentValues.publicKeyEcdhOid)
    for entry in entries {
      guard
        case .chipAuthenticationInfo(
          let label,
          let oid,
          _,
          let keyIdentifier
        ) = entry,
        label == TravelDocumentValues.chipAuthenticationEcdhAes256Label
      else {
        continue
      }
      for candidate in entries {
        guard
          case .chipAuthenticationPublicKeyInfo(
            let keyOid,
            let publicKey,
            let keyCandidateIdentifier
          ) = candidate,
          keyOid == expectedKeyOid,
          keyCandidateIdentifier == keyIdentifier
        else {
          continue
        }
        return ChipAuthenticationInputs(
          protocolOid: oid,
          protocolLabel: label,
          publicKeyPoint: publicKey.publicKeyBits,
          keyIdentifier: keyIdentifier
        )
      }
    }
    return nil
  }

  private static func pairKey(_ first: UInt8, _ second: UInt8) -> UInt16 {
    (UInt16(first) << UInt8.bitWidth) | UInt16(second)
  }

  private static func classifyEntry(in bytes: Data, sequence: DerReader.Element) -> Entry? {
    var reader = DerReader(bytes, within: sequence)
    guard
      let oidElement = reader.next(),
      oidElement.tag == DerValues.tagObjectIdentifier,
      !oidElement.content.isEmpty
    else {
      return nil
    }
    let oid = reader.contentData(of: oidElement)
    let prefix = Data(TravelDocumentValues.protocolOidPrefix)
    guard oid.starts(with: prefix), oid.count > prefix.count else {
      return .other(oid: oid)
    }
    let category = oid[oid.startIndex + prefix.count]
    switch category {
    case TravelDocumentValues.chipAuthenticationArc:
      let tail = Data(oid.dropFirst(prefix.count + 1))
      guard let label = chipAuthenticationLabel(tail: tail) else {
        return .other(oid: oid)
      }
      let version = readUnsigned32(from: &reader, in: bytes)
      let keyIdentifier = readUnsigned32(from: &reader, in: bytes)
      return .chipAuthenticationInfo(
        protocolLabel: label,
        oid: oid,
        version: version,
        keyIdentifier: keyIdentifier
      )

    case TravelDocumentValues.publicKeyArc:
      guard
        let spkiElement = reader.next(),
        spkiElement.tag == DerValues.tagSequence,
        let publicKey = ChipAuthenticationPublicKey(
          subjectPublicKeyInfoContent: reader.contentData(of: spkiElement)
        )
      else {
        return nil
      }
      let keyIdentifier = readUnsigned32(from: &reader, in: bytes)
      return .chipAuthenticationPublicKeyInfo(
        oid: oid,
        publicKey: publicKey,
        keyIdentifier: keyIdentifier
      )

    case TravelDocumentValues.terminalAuthenticationArc:
      return .terminalAuthenticationInfo(oid: oid)

    default:
      return .other(oid: oid)
    }
  }

  private static func chipAuthenticationLabel(tail: Data) -> String? {
    let expectedArcCount = 2
    guard tail.count == expectedArcCount else { return nil }
    let agreement = tail[tail.startIndex]
    let cipher = tail[tail.startIndex + 1]
    guard
      agreement & DerValues.oidContinuationBit == 0,
      cipher & DerValues.oidContinuationBit == 0
    else {
      return nil
    }
    return Self.chipAuthenticationLabels[pairKey(agreement, cipher)] ?? "id-CA-?"
  }

  private static func readUnsigned32(
    from reader: inout DerReader,
    in bytes: Data
  ) -> UInt32? {
    guard
      let element = reader.next(),
      element.tag == DerValues.tagInteger,
      !element.content.isEmpty
    else {
      return nil
    }
    let raw = Array(bytes[element.content])
    guard let first = raw.first, first & DerValues.signBitMask == 0 else {
      return nil
    }
    let trimmed = first == 0 ? Array(raw.dropFirst()) : raw
    guard trimmed.count <= MemoryLayout<UInt32>.size else { return nil }
    var value: UInt32 = 0
    for byte in trimmed {
      value = (value << UInt8.bitWidth) | UInt32(byte)
    }
    return value
  }
}
