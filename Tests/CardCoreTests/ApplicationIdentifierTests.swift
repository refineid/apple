// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct ApplicationIdentifierTests {
  @Test
  internal func fineidApplicationConstantExists() {
    let wire = WireHex.data("A000000063504B43532D3135")
    #expect(ApplicationIdentifier.fineidApplication == ApplicationIdentifier(data: wire))
    #expect(
      ApplicationIdentifier(hexDigits: "a000000063504b43532d3135")
        == ApplicationIdentifier(data: wire))
  }

  @Test
  internal func refusesWrongLengths() {
    // ISO/IEC 7816-5 requires a five-octet RID and at most eleven PIX octets.
    for text in ["A0000000", "A000000077010800070000FE0000010000"] {
      #expect(ApplicationIdentifier(hexDigits: text) == nil)
      #expect(ApplicationIdentifier(data: WireHex.data(text)) == nil)
    }
    // Odd number of hex digits.
    #expect(ApplicationIdentifier(hexDigits: "A00000006") == nil)
    #expect(ApplicationIdentifier(hexDigits: "") == nil)
  }

  @Test
  internal func refusesNonHexInput() {
    for input in [
      "A0000000635G", "A0 00 00 00 63", "+000000063", "A000+00063", "A0000000-0",
      "A0000000\u{FF16}3", "A00000006\u{301}3", "A0000000 3", "A0000000\n3",
    ] {
      #expect(ApplicationIdentifier(hexDigits: input) == nil)
      #expect(Data(strictHexadecimal: input) == nil)
    }
  }

  @Test
  internal func acceptsBoundaryLengths() {
    // ISO/IEC 7816-5 permits an RID alone through the longest RID and PIX.
    let ridOnly = "A000000063"
    let full = "A000000077010800070000FE00000100"
    for text in [ridOnly, full] {
      let wire = WireHex.data(text)
      #expect(ApplicationIdentifier(hexDigits: text) != nil)
      #expect(ApplicationIdentifier(hexDigits: text) == ApplicationIdentifier(data: wire))
    }
  }

  @Test("The shared decoder reads every octet in both cases")
  internal func allOctets() {
    let octets = Data(UInt8.min...UInt8.max)
    for spelling in [octets.hexadecimal, octets.hexadecimal.uppercased()] {
      #expect(Data(strictHexadecimal: spelling) == octets)
    }
    #expect(Data(strictHexadecimal: "A") == nil)
    #expect(Data(strictHexadecimal: "") == Data())
  }
}
