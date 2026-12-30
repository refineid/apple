// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

/// The origin-bound challenge rule for authentication signs (DVV SCS
/// specification v1.3 §2.1, §3.7).
@Suite
internal struct ScsChallengeTests {
  private static let origin = "https://dvv.fineid.fi"

  /// 64 characters, the specification's floor.
  private func longNonce() -> String {
    String(repeating: "a1b2c3d4", count: 8)
  }

  private func refusal(_ challenge: String, origin: String?) -> String? {
    ScsAuthenticationChallenge.refusal(
      content: Data(challenge.utf8), origin: origin)
  }

  @Test
  internal func acceptsTheBoundChallenge() {
    #expect(refusal("\(Self.origin);\(longNonce())", origin: Self.origin) == nil)
  }

  @Test
  internal func wireFieldsUseExactOctets() throws {
    let expectedOrigin = "https://K.example"
    let nonce = longNonce()
    let lookalike = "https://\u{212A}.example"
    for mismatch in ["\u{FEFF}" + expectedOrigin, lookalike] {
      #expect(refusal(mismatch + ";" + nonce, origin: expectedOrigin) != nil)
    }
    #expect(refusal(expectedOrigin + ";" + nonce + ";\u{301}", origin: expectedOrigin) != nil)
    let combining = "\u{301}" + nonce
    #expect(refusal(expectedOrigin + ";" + combining, origin: expectedOrigin) == nil)
    let bytes = Data((expectedOrigin + ";" + combining + ";key").utf8)
    let value = try ScsAuthenticationChallenge.nonce(
      in: bytes, origin: expectedOrigin, serverKey: "key")
    #expect(value == Data(combining.utf8))
    for bad in [lookalike + ";" + nonce + ";key", expectedOrigin + ";" + nonce + ";\u{301};key"] {
      #expect(throws: ScsAuthenticationChallenge.Invalid.self) {
        try ScsAuthenticationChallenge.nonce(
          in: Data(bad.utf8), origin: expectedOrigin, serverKey: "key")
      }
    }
  }

  @Test
  internal func rejectsAMissingOriginHeader() {
    let reason = refusal("\(Self.origin);\(longNonce())", origin: nil)
    #expect(reason?.contains("missing Origin") == true)
  }

  @Test
  internal func rejectsAnOriginMismatch() {
    let reason = refusal("https://attacker.example;\(longNonce())", origin: Self.origin)
    #expect(reason?.contains("does not match") == true)
  }

  @Test
  internal func rejectsAShortNonce() {
    let reason = refusal("\(Self.origin);tooshort", origin: Self.origin)
    #expect(reason?.contains("too short") == true)
  }

  @Test
  internal func rejectsAMissingSeparator() {
    let reason = refusal(Self.origin + longNonce(), origin: Self.origin)
    #expect(reason?.contains("; separator") == true)
  }

  @Test
  internal func rejectsASpaceSeparator() {
    // The v1.3 changelog makes the semicolon mandatory; the space
    // form some older services sent is refused.
    let reason = refusal("\(Self.origin) \(longNonce())", origin: Self.origin)
    #expect(reason?.contains("; separator") == true)
  }

  @Test
  internal func rejectsNonUtf8Content() {
    let reason = ScsAuthenticationChallenge.refusal(
      content: WireHex.data("FFFE00"), origin: Self.origin)
    #expect(reason?.contains("UTF-8") == true)
  }
}
