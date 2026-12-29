// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import CardCore

@Suite
internal struct DerObjectIdentifierTests {
  /// ITU-T X.690 (2021) section 8.19.5, the joint root with second arc 999.
  private static let joint = "2.999.3"
  private static let jointContent = WireHex.data("883703")
  private static let jointEncoding = WireHex.data("0603883703")

  @Test
  internal func combinesTheFirstTwoArcsBeforeBase128Encoding() throws {
    let identifier = try #require(DerObjectIdentifier(dotted: Self.joint))
    #expect(identifier.content == Self.jointContent)
    #expect(DerEncoder.objectIdentifier(Self.joint) == Self.jointEncoding)
    let framing = Data("record".utf8)
    let slice = (framing + Self.jointContent).dropFirst(framing.count)
    let parsed = try #require(DerObjectIdentifier(content: slice))
    #expect(parsed == identifier)
    #expect(parsed.dotted == Self.joint)
  }

  @Test
  internal func separateRootsAtTheSubidentifierBoundaries() throws {
    // X.690 sections 8.19.2 and 8.19.4, including the first transition to two octets.
    let boundaries = [
      "0.0": "00", "0.39": "27", "1.0": "28", "1.39": "4F",
      "2.0": "50", "2.47": "7F", "2.48": "8100", "2.999.3": "883703",
    ]
    for (dotted, hex) in boundaries {
      let expected = WireHex.data(hex)
      let parsed = try #require(DerObjectIdentifier(content: expected))
      #expect(parsed.dotted == dotted)
      #expect(DerObjectIdentifier(dotted: dotted)?.content == expected)
    }
  }

  @Test
  internal func dottedComponentsAreNeverDroppedOrMerged() {
    let invalid = [
      "", "1", ".", ".1.2", "1.2.", "1..2", "1.2.x.3", "1.+2", "1.-2",
      " 1.2", "1.02", "1.2.00", "0.40", "1.40", "3.0", "2.\(UInt.max)",
      "0.0.\(UInt.max)0", "\(UInt.max).1",
    ]
    for dotted in invalid {
      #expect(DerObjectIdentifier(dotted: dotted) == nil)
      #expect(DerEncoder.objectIdentifier(dotted).isEmpty)
    }
  }

  @Test
  internal func nonMinimalUnfinishedAndOversizedArcsFailAsAUnit() {
    // X.690 section 8.19.2, the continuation bit requires another octet.
    let leadingZero = WireHex.data("8000")
    let laterZero = WireHex.data("2A8001")
    let missingTerminator = WireHex.data("2A81")
    let missingHead = WireHex.data("88")
    let overflow = WireHex.data("82808080808080808000")
    for content in [
      Data(), leadingZero, laterZero, missingTerminator, missingHead,
      overflow, Self.jointContent + overflow,
    ] {
      #expect(DerObjectIdentifier(content: content) == nil)
    }
  }

  @Test
  internal func everyAcceptedOctetPairRoundTrips() {
    for pair in UInt16.min...UInt16.max {
      var networkOrder = pair.bigEndian
      let content = withUnsafeBytes(of: &networkOrder) { Data($0) }
      guard let parsed = DerObjectIdentifier(content: content) else { continue }
      if parsed.content != content || DerObjectIdentifier(dotted: parsed.dotted) != parsed {
        Issue.record("Object identifier changed on re-encoding")
        return
      }
    }
  }

  @Test
  internal func appendingArcsPreservesTheExactRegisteredParent() throws {
    let parent = DerObjectIdentifier(registered: "2.999")
    let child = try #require(DerObjectIdentifier(dotted: Self.joint))
    let terminal: UInt = 3
    #expect(child == parent.appending(terminal))
    #expect(child.suffix(after: parent) == [terminal])
    #expect(parent.suffix(after: child) == nil)
    #expect(child.suffix(after: DerObjectIdentifier(registered: "2.99")) == nil)
    let maximum = parent.appending(UInt.max)
    #expect(DerObjectIdentifier(content: maximum.content) == maximum)
  }
}
