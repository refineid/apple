// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

/// Reading the travel document's `EF.SOD` inventory and `EF.DG7` signature
/// over a scripted card using SFI header probe + direct-offset chunks.
@Suite
internal struct TravelDocumentInventoryTests {
  /// Builds a minimal valid `EF.SOD` (`[APPLICATION 23]` -> `ContentInfo` ->
  /// `SignedData` -> `LDSSecurityObject`) listing `groups` in the given order.
  private static func buildSod(groups: [UInt8]) -> Data {
    let sha256Oid = DerEncoder.objectIdentifier("2.16.840.1.101.3.4.2.1")
    let hashAlg = DerEncoder.sequence([sha256Oid, DerEncoder.null()])
    let dummyHash = Data(repeating: 0xAA, count: 32)
    let entries = groups.map { num in
      DerEncoder.sequence([
        DerEncoder.tlv(0x02, Data([num])),
        DerEncoder.octetString(dummyHash),
      ])
    }
    let lds = DerEncoder.sequence([
      DerEncoder.tlv(0x02, Data([0x00])),
      hashAlg,
      DerEncoder.sequence(entries),
    ])
    let encap = DerEncoder.sequence([
      DerEncoder.objectIdentifier("2.23.136.1.1.1"),
      DerEncoder.tlv(0xA0, DerEncoder.octetString(lds)),
    ])
    let signedData = DerEncoder.sequence([
      DerEncoder.tlv(0x02, Data([0x03])),
      DerEncoder.setOf([hashAlg]),
      encap,
      DerEncoder.setOf([]),
    ])
    let contentInfo = DerEncoder.sequence([
      DerEncoder.objectIdentifier("1.2.840.113549.1.7.2"),
      DerEncoder.tlv(0xA0, signedData),
    ])
    return DerEncoder.tlv(0x77, contentInfo)
  }

  /// Script for SFI header probe (4 bytes) + chunked direct-offset reads (<= 223 B).
  internal static func sfiReadScript(sfi: UInt8, file: Data) -> [(String, String)] {
    let parameter1 = String(format: "%02X", 0x80 | sfi)
    let probe = file.prefix(4)
    var script: [(String, String)] = [
      ("00B0\(parameter1)0004", probe.map { String(format: "%02X", $0) }.joined() + "9000")
    ]
    var offset = 4
    let maxChunk = 223
    while offset < file.count {
      let end = min(offset + maxChunk, file.count)
      let chunk = file[offset..<end]
      let offsetHex = String(format: "%04X", offset)
      let expectedHex = String(format: "%02X", chunk.count)
      script.append(
        (
          "00B0\(offsetHex)\(expectedHex)",
          chunk.map { String(format: "%02X", $0) }.joined() + "9000"
        )
      )
      offset = end
    }
    return script
  }

  @Test
  internal func sodInventoryParsesAndSortsDataGroupNumbers() throws {
    let sod = Self.buildSod(groups: [14, 2, 7, 1])
    let channel = ScriptedChannel(Self.sfiReadScript(sfi: 0x1D, file: sod))
    let operations = CardOperations(channel: channel)

    let inventory = try operations.readDataGroupInventory()

    #expect(inventory.dataGroups == [.dg1, .dg2, .dg7, .dg14])
    #expect(inventory.count == 4)
    #expect(inventory.carriesDisplayedSignature)
    #expect(channel.isExhausted)
  }

  @Test
  internal func sodRejectsDuplicateOrOutOfRangeDataGroupNumbers() {
    #expect(SecurityObjectFile(bytes: Self.buildSod(groups: [1, 1])) == nil)
    #expect(SecurityObjectFile(bytes: Self.buildSod(groups: [0])) == nil)
    #expect(SecurityObjectFile(bytes: Self.buildSod(groups: [17])) == nil)
  }

  @Test
  internal func absentDisplayedSignatureDoesNotReadDataGroupSeven() throws {
    let sod = Self.buildSod(groups: [1, 2, 14])
    let channel = ScriptedChannel(Self.sfiReadScript(sfi: 0x1D, file: sod))
    let operations = CardOperations(channel: channel)

    #expect(try operations.readDisplayedSignature() == nil)
    #expect(channel.isExhausted)
  }

  @Test
  internal func oneInventoryGatesTheDisplayedSignature() throws {
    let sod = Self.buildSod(groups: [1, 2, 7])
    let signature = WireHex.data("67180201015F4312FFD8FFDA0008010100003F0001FF0002FFD9")
    let channel = ScriptedChannel(
      Self.sfiReadScript(sfi: 0x1D, file: sod)
        + Self.sfiReadScript(sfi: 0x07, file: signature)
    )
    let operations = CardOperations(channel: channel)
    let inventory = try operations.readDataGroupInventory()

    #expect(
      try operations.readDisplayedSignature(listedBy: inventory)?.bytes
        == WireHex.data("FFD8FFDA0008010100003F0001FF0002FFD9")
    )
    #expect(channel.isExhausted)
  }

  @Test
  internal func selectEmrtdClassifies6A82And6A86AsTravelDocumentNotPresent() {
    let aid = "A0000002471001"
    for statusWord in ["6A82", "6A86"] {
      let channel = ScriptedChannel([("00A4040C07" + aid, statusWord)])
      let operations = CardOperations(channel: channel)
      #expect(throws: CardOperationError.travelDocumentNotPresent) {
        try operations.selectTravelDocumentApplication()
      }
      #expect(channel.isExhausted)
    }
  }
}
