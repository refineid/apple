// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

@Suite
internal struct CpaceInputTests {
  /// RAPP section 6.1.1, Option B.
  private static let wideBytes = 64
  /// Canonical generator and little-endian group order from RFC 9496 section 4.
  private static let generator = "e2f2ae0a6abc4e71a884a961c500515f58e30b6aa582dd8db6a65945e08d2d76"
  private static let order = "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010"

  /// First transition to a multi-octet length, draft-irtf-cfrg-cpace-21 Appendix A.1.2.
  private static let singleOctetLimit = 127
  private static let finalSingleOctet = "7f"
  private static let initialTwoOctets = "8001"

  @Test
  internal func lengthPrefixFollowsTheActualPayload() throws {
    let short = Data(repeating: UInt8(ascii: "X"), count: Self.singleOctetLimit)
    let long = short + Data("Y".utf8)
    let first = try Data(hex: Self.finalSingleOctet) + short
    let second = try Data(hex: Self.initialTwoOctets) + long
    #expect(cpaceLvCat([short, long, Data()]) == first + second + Data([0]))
  }

  @Test
  internal func aWideInputCanBeASliceWithANonzeroStartIndex() throws {
    let encoded = try Data(hex: Self.generator)
    let point = try #require(RistrettoPoint.decompress(encoded))
    let one = Data([1]) + Data(repeating: 0, count: Self.wideBytes - 1)
    let slice = (Data("prefix".utf8) + one).suffix(Self.wideBytes)
    let scalar = try CpaceScalar(randomBytes: slice)
    #expect(scalar.multiplied(by: point).compress() == encoded)
  }

  @Test
  internal func theSamplerRefusesEveryOtherWidthAndZeroResidues() throws {
    for size in 0...(Self.wideBytes + Self.wideBytes) where size != Self.wideBytes {
      let candidate = Data(repeating: UInt8(ascii: "X"), count: size)
      #expect(throws: RappCpaceError.invalidScalar) {
        try CpaceScalar(randomBytes: candidate)
      }
    }
    let orderBytes = try Data(hex: Self.order)
    let multiple = orderBytes + Data(repeating: 0, count: Self.wideBytes - orderBytes.count)
    for bytes in [Data(repeating: 0, count: Self.wideBytes), multiple] {
      #expect(throws: RappCpaceError.invalidScalar) {
        try CpaceScalar(randomBytes: bytes)
      }
    }
  }

  @Test
  internal func pairingCodeRejectsNonAsciiEquivalents() throws {
    #expect(try cpacePasswordString("ABCDEF") == "ABCDEF")
    #expect(try cpacePasswordString("K23456") == "K23456")
    #expect(throws: RappCpaceError.invalidCode) {
      try cpacePasswordString("\u{212A}23456")
    }
    #expect(throws: RappCpaceError.invalidCode) {
      try cpacePasswordString("K2345")
    }
  }
}
