// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct IcaoTlvTests {
  @Test
  internal func readsAFourOctetLength() {
    let group = WireHex.data("618400000002AABB")
    #expect(IcaoTlv.exact(group, tag: .dataGroup1) == WireHex.data("AABB"))
  }

  @Test
  internal func refusesUnsupportedOrTruncatedLengths() {
    for hex in [
      "6180", "6181", "618200", "6184FFFFFFFF",
      "61850000000001AA", "6188FFFFFFFFFFFFFFFF",
    ] {
      #expect(IcaoTlv.exact(WireHex.data(hex), tag: .dataGroup1) == nil)
    }
  }

  @Test
  internal func failedReadsDoNotConsumePartialOrWrongClassTags() {
    var fields = IcaoTlv(WireHex.data("FF7F6101AA5F4301BB").dropFirst())
    #expect(fields.take(.dataGroup1) == nil)
    #expect(fields.take(.biometricGroup) == WireHex.data("AA"))
    #expect(fields.take(.primitiveBlock) == nil)
    #expect(fields.take(.displayedSignature) == WireHex.data("BB"))
    #expect(fields.isEmpty)
    for hex in ["5F", "5F43", "5F4302AA", "7F4301AA", "4301AA"] {
      var short = IcaoTlv(WireHex.data(hex))
      #expect(short.take(.displayedSignature) == nil)
      #expect(!short.isEmpty)
    }
  }

  @Test
  internal func machineReadableZoneMustFillItsOwnGroup() {
    let group = WireHex.data("61055F1F024142")
    #expect(CardOperations.extractMachineReadableZone(from: group) == "AB")
    for hex in [
      "61045F1F024142", "61057F1F024142", "61055F1F02414200", "61065F1F02414200",
      "61085F1F01415F1F0142",
    ] {
      #expect(CardOperations.extractMachineReadableZone(from: WireHex.data(hex)) == nil)
    }
  }
}
