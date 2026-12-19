// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Validated RSA public key extraction for Active Authentication (`EF.DG15`).
extension Iso9796Ds1 {
  /// Validated RSA public key extracted from `EF.DG15` `SubjectPublicKeyInfo`.
  ///
  /// Enforces odd modulus, positive odd exponent `>= 3`, and bounded modulus
  /// width (`1024...4096` bits) at construction.
  public struct RsaPublicKey: Equatable, Sendable {
    /// Unsigned big-endian modulus bytes (leading sign zero stripped).
    public let modulus: Data

    /// Validated public exponent.
    public let exponent: UInt64

    /// PKCS#1 DER `RSAPublicKey` bytes backing platform raw RSA recovery.
    internal let pkcs1Der: Data

    /// Parses and validates an `EF.DG15` file (`[APPLICATION 15]` wrapping a
    /// `SubjectPublicKeyInfo` `SEQUENCE`).
    public init?(dataGroup15 bytes: Data) {
      var outer = DerReader(bytes)
      guard
        let envelope = outer.next(),
        envelope.tag == TravelDocumentValues.dataGroup15Tag,
        outer.isAtEnd
      else {
        return nil
      }
      self.init(subjectPublicKeyInfo: outer.contentData(of: envelope))
    }

    /// Parses and validates a standalone RSA `SubjectPublicKeyInfo` DER `SEQUENCE`.
    public init?(subjectPublicKeyInfo spki: Data) {
      var outer = DerReader(spki)
      guard
        let sequence = outer.next(),
        sequence.tag == DerValues.tagSequence,
        outer.isAtEnd
      else {
        return nil
      }
      var children = DerReader(spki, within: sequence)
      guard
        let algElement = children.next(),
        algElement.tag == DerValues.tagSequence,
        let keyBitsElement = children.next(),
        keyBitsElement.tag == DerValues.tagBitString,
        children.isAtEnd
      else {
        return nil
      }
      var algReader = DerReader(spki, within: algElement)
      guard
        let oidElement = algReader.next(),
        oidElement.tag == DerValues.tagObjectIdentifier,
        algReader.contentData(of: oidElement) == Data(TravelDocumentValues.rsaEncryptionOid)
      else {
        return nil
      }
      if let params = algReader.next() {
        guard params.tag == DerValues.tagNull, params.content.isEmpty, algReader.isAtEnd else {
          return nil
        }
      }
      let bitString = children.contentData(of: keyBitsElement)
      guard
        bitString.count > DerValues.bitStringPrefixByteCount,
        bitString.first == DerValues.bitStringNoUnusedBits
      else {
        return nil
      }
      let pkcs1 = Data(bitString.dropFirst(DerValues.bitStringPrefixByteCount))
      self.init(pkcs1PublicKey: pkcs1)
    }

    /// Parses and validates a PKCS#1 `RSAPublicKey` DER `SEQUENCE`.
    internal init?(pkcs1PublicKey pkcs1: Data) {
      var outer = DerReader(pkcs1)
      guard
        let sequence = outer.next(),
        sequence.tag == DerValues.tagSequence,
        outer.isAtEnd
      else {
        return nil
      }
      var fields = DerReader(pkcs1, within: sequence)
      guard
        let modulusElement = fields.next(),
        modulusElement.tag == DerValues.tagInteger,
        let exponentElement = fields.next(),
        exponentElement.tag == DerValues.tagInteger,
        fields.isAtEnd
      else {
        return nil
      }
      guard
        let modulusBytes = Self.unsignedPositiveInteger(fields.contentData(of: modulusElement)),
        modulusBytes.count >= TravelDocumentValues.rsaMinimumModulusByteCount,
        modulusBytes.count <= TravelDocumentValues.rsaMaximumModulusByteCount,
        let lastByte = modulusBytes.last,
        lastByte & TravelDocumentValues.rsaOddModulusBitMask != 0
      else {
        return nil
      }
      guard
        let exponentBytes = Self.unsignedPositiveInteger(fields.contentData(of: exponentElement)),
        exponentBytes.count <= MemoryLayout<UInt64>.size
      else {
        return nil
      }
      var exponentValue: UInt64 = 0
      for byte in exponentBytes {
        exponentValue = (exponentValue << UInt8.bitWidth) | UInt64(byte)
      }
      guard
        exponentValue >= TravelDocumentValues.rsaMinimumExponent,
        exponentValue & UInt64(TravelDocumentValues.rsaOddModulusBitMask) != 0
      else {
        return nil
      }
      self.modulus = modulusBytes
      self.exponent = exponentValue
      self.pkcs1Der = pkcs1
    }

    private static func unsignedPositiveInteger(_ raw: Data) -> Data? {
      guard let first = raw.first, first & DerValues.signBitMask == 0 else {
        return nil
      }
      if first == 0 {
        let stripped = Data(raw.dropFirst())
        guard let next = stripped.first, next & DerValues.signBitMask != 0 else {
          return nil
        }
        return stripped
      }
      return raw
    }
  }
}
