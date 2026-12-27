// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Independent FINEID credential vectors built from synthetic entries.
internal enum FineidTestVector {
  case change(Reference, current: Entry, new: Entry)
  case command(CommandApdu)
  case probe(Reference)
  case resetAfterPukVerification(Reference, new: Entry)
  case unblockCitizenPin1(new: Entry)
  case verify(Reference, Entry)

  /// FINEID S1 v4.2 sections 3.5.1-3.5.4 and S4-2 v4.0 sections 4.2-4.3.
  internal enum Reference: UInt8 {
    case citizenPin1 = 0x11
    case citizenPin2 = 0x82
    case citizenPuk = 0x83
    case organizationPinAuth = 0x03
    case organizationPinSig = 0x04
    case organizationPuk = 0x12

    /// S1 section 3.5.2 pads the citizen PIN block with zeroes to twelve
    /// octets.
    ///
    /// S4-2 section 4.2 sends the organization digits directly.
    private static let citizenBlockLength = 12

    fileprivate func block(_ entry: Entry) -> Data {
      let digits = Data(entry.rawValue.utf8)
      switch self {
      case .citizenPin1, .citizenPin2, .citizenPuk:
        return digits + Data(repeating: .zero, count: Self.citizenBlockLength - digits.count)
      case .organizationPinAuth, .organizationPinSig, .organizationPuk:
        return digits
      }
    }
  }

  /// Test-only inputs shared by the independent vectors and the virtual holders.
  internal enum Entry: String {
    case changedPin1 = "4321"
    case changedPin2 = "654321"
    case longestPin = "123456789012"
    case pin1 = "1234"
    case puk = "12345678"
    case sixDigits = "123456"
  }

  /// ISO/IEC 7816-4 sections 11.5.6-11.5.8.
  private enum Instruction: UInt8 {
    case changeReferenceData = 0x24
    case resetRetryCounter = 0x2C
    case verify = 0x20
  }

  /// Plain interindustry class on the basic channel (ISO/IEC 7816-4 section 5.1.1).
  private static let interindustryClass: UInt8 = 0x00
  /// Ordinary VERIFY, CHANGE or RESET with the current code (FINEID S1 section 3.5).
  private static let standardP1: UInt8 = 0x00
  /// RESET carries only the new PIN after PUK verification (S4-2 section 4.3.2).
  private static let resetWithoutPukP1: UInt8 = 0x02

  /// Qualified key local to DF.ESIGN (IAS-ECC v1.0.1 section 4.4, FINEID S4-2).
  internal static let localQualifiedKey: UInt8 = 0x82
  /// FIPS 180-4, section 6.2, SHA-256 digest in octets.
  private static let sha256DigestLength = 32
  internal static let sha256Digest = Data(repeating: UInt8(ascii: "h"), count: sha256DigestLength)
  /// FIPS 180-4, section 6.5, SHA-384 digest in octets.
  private static let sha384DigestLength = 48
  internal static let sha384Digest = Data(repeating: UInt8(ascii: "H"), count: sha384DigestLength)
  /// FINEID S1 section 3.8 returns the two P-384 scalars at fixed width.
  private static let p384SignatureLength = 96
  internal static let p384Signature = Data(repeating: UInt8(ascii: "s"), count: p384SignatureLength)
  /// The first 2048 bits fill one short response (ISO/IEC 7816-4 section 5).
  private static let rsa2048SignatureLength = 256
  internal static let rsa2048Signature = Data(
    repeating: UInt8(ascii: "R"), count: rsa2048SignatureLength)
  /// RSA-3072 leaves another 1024 bits for GET RESPONSE (ISO/IEC 7816-4 section 11.7.1).
  internal static let continuationLength: UInt8 = 128
  internal static let continuation = Data(
    repeating: UInt8(ascii: "r"), count: Int(continuationLength))

  internal var encoded: Data {
    switch self {
    case .command(let command):
      command.encoded
    case .probe(let reference):
      Self.request(.verify, reference, body: Data())
    case .verify(let reference, let entry):
      Self.request(.verify, reference, body: reference.block(entry))
    case .change(let reference, let current, let new):
      Self.request(
        .changeReferenceData, reference, body: reference.block(current) + reference.block(new))
    case .unblockCitizenPin1(let new):
      Self.request(
        .resetRetryCounter, .citizenPin1,
        body: Reference.citizenPuk.block(.puk) + Reference.citizenPin1.block(new))
    case .resetAfterPukVerification(let reference, let new):
      Self.request(
        .resetRetryCounter, reference, body: reference.block(new),
        parameter1: Self.resetWithoutPukP1)
    }
  }

  private static func request(
    _ instruction: Instruction, _ reference: Reference, body: Data, parameter1: UInt8 = standardP1
  ) -> Data {
    Data([
      interindustryClass, instruction.rawValue, parameter1, reference.rawValue, UInt8(body.count),
    ])
      + body
  }
}
