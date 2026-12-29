// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// X9.62 ECDSA signatures at the raw card, XML and Web eID boundaries.
///
/// The card supplies the fixed-width pair R || S (FINEID S1 v4.2 section 3.8.3).
/// Security.framework uses Ecdsa-Sig-Value (RFC 3279 section 2.2.3).
/// This adapter checks the representation. Security verifies the signature.
public enum EcdsaSignature {
  /// EC key sizes for card signatures and XML verification.
  internal enum Curve: Int, CaseIterable, Sendable {
    /// SEC 2 section 2.4.2, secp256r1.
    case p256 = 256

    /// SEC 2 section 2.5.1, secp384r1.
    case p384 = 384

    /// SEC 2 section 2.6.1, secp521r1.
    case p521 = 521

    /// RFC 7518 section 3.4 rounds each component up to whole octets.
    internal var componentSize: Int {
      (rawValue + UInt8.bitWidth - 1) / UInt8.bitWidth
    }

    internal var signatureSize: Int { componentSize + componentSize }

    fileprivate func accepts(_ magnitude: Data) -> Bool {
      let unusedBits = componentSize * UInt8.bitWidth - rawValue
      guard magnitude.count == componentSize, let first = magnitude.first,
        first.leadingZeroBitCount >= unusedBits
      else { return false }
      return magnitude.contains { $0 != 0 }
    }
  }

  /// Encode one raw signature of a supported width.
  public static func derFromRawConcatenation(_ raw: Data) -> Data? {
    guard let curve = Curve.allCases.first(where: { $0.signatureSize == raw.count })
    else { return nil }
    return derFromRawConcatenation(raw, curve: curve)
  }

  /// A certificate or algorithm that specifies a curve fixes the exact width.
  internal static func derFromRawConcatenation(_ raw: Data, curve: Curve) -> Data? {
    guard raw.count == curve.signatureSize else { return nil }
    let first = raw.prefix(curve.componentSize)
    let second = raw.suffix(curve.componentSize)
    guard curve.accepts(first), curve.accepts(second) else { return nil }
    return DerEncoder.sequence([
      DerEncoder.unsignedInteger(first), DerEncoder.unsignedInteger(second),
    ])
  }

  /// Decode exactly two positive DER INTEGERs into a fixed-width R || S.
  internal static func rawConcatenation(fromDer der: Data, curve: Curve) -> Data? {
    var envelope = DerReader(der)
    guard let sequence = envelope.next(), sequence.tag == DerValues.tagSequence,
      envelope.isAtEnd
    else { return nil }
    var components = DerReader(der, within: sequence)
    guard let first = readComponent(from: &components, curve: curve),
      let second = readComponent(from: &components, curve: curve), components.isAtEnd
    else { return nil }

    // Re-encoding checks minimal lengths, positive signs and necessary sign
    // octets together (X.690 sections 8.3 and 10.1).
    let raw = first + second
    guard derFromRawConcatenation(raw, curve: curve) == der else { return nil }
    return raw
  }

  private static func readComponent(from reader: inout DerReader, curve: Curve) -> Data? {
    guard let integer = reader.next(), integer.tag == DerValues.tagInteger,
      !integer.content.isEmpty, integer.content.count <= curve.componentSize + 1
    else { return nil }
    let signed = reader.contentData(of: integer)
    let magnitude = signed.first == 0 ? signed.dropFirst() : signed
    guard magnitude.count <= curve.componentSize else { return nil }
    return Data(repeating: 0, count: curve.componentSize - magnitude.count) + magnitude
  }
}
