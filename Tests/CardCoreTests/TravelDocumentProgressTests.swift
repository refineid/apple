// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Testing

@testable import CardCore

@Suite
internal struct TravelDocumentProgressTests {
  private struct Script {
    let commands: [(String, String)]
    let overhead: Int
    let inventory: Data

    init(signature: Bool) {
      let raw = Data(TravelDocumentMrzTests.sampleTd3Mrz().utf8)
      let zone = DerEncoder.tlv(0x61, Data([0x5F, 0x1F, UInt8(raw.count)]) + raw)
      var groups: [(UInt8, Data)] = [(1, zone), (2, WireHex.data("75050102030405"))]
      if signature { groups.append((7, WireHex.data("6703111213"))) }
      let sod = TravelDocumentMrzTests.buildSod(
        hashes: groups.map { ($0.0, Data(SHA256.hash(data: $0.1))) })
      inventory = sod
      overhead = sod.count + zone.count
      commands =
        TravelDocumentInventoryTests.sfiReadScript(sfi: 0x1D, file: sod)
        + TravelDocumentInventoryTests.sfiReadScript(sfi: 0x01, file: zone)
    }
  }

  @Test
  internal func detailsReadSkipsBothImagesAndBindsEachLaterRead() throws {
    let script = Script(signature: true)
    let details = ScriptedChannel(script.commands)
    let result = try CardOperations(channel: details).readTravelFiles(
      selection: [], expectedSecurityObject: nil
    ) { event in
      #expect(event.total == script.overhead)
    }
    #expect(result.integrity.matchedGroups == [.dg1])
    #expect(details.isExhausted)
    let same = ScriptedChannel(
      script.commands + [("00B0820004", "750501029000"), ("00B0820403", "0304059000")])
    let portrait = try CardOperations(channel: same).readTravelFiles(
      selection: .portrait, expectedSecurityObject: result.sod
    ) { _ in
      // Meter covered separately.
    }
    #expect(portrait.integrity.matchedGroups == [.dg1, .dg2])
    #expect(same.isExhausted)
    let other = Script(signature: false)
    let swapped = ScriptedChannel(
      TravelDocumentInventoryTests.sfiReadScript(sfi: 0x1D, file: other.inventory))
    #expect(throws: CardOperationError.travelDocumentMismatch) {
      try CardOperations(channel: swapped).readTravelFiles(
        selection: .portrait, expectedSecurityObject: result.sod
      ) { _ in
        Issue.record("Progress on a different document")
      }
    }
    #expect(swapped.isExhausted)
  }

  @Test
  internal func differentLeafStopsBeforeSelectingTravelApplication() {
    let channel = ScriptedChannel([
      ("00A4040C0CA000000063504B43532D3135", "9000"),
      ("00A4020C024331", "9000"),
      ("00B0000080", "30030401BB9000"),
    ])
    #expect(throws: CardOperationError.travelDocumentMismatch) {
      try CardOperations(channel: channel).selectTravelDocument(
        matching: .exact(WireHex.data("30030401BC")))
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func correctedLengthExcludesRepeatedBytes() throws {
    let script = Script(signature: false)
    let channel = ScriptedChannel(
      script.commands + [
        ("00B0820004", "750501029000"), ("00B0820403", "03046C02"),
        ("00B0820402", "03049000"), ("00B0000601", "056282"),
      ])
    var events: [Int] = []
    _ = try CardOperations(channel: channel).readTravelFiles(
      selection: .portrait, expectedSecurityObject: nil
    ) { event in
      events.append(event.accepted - script.overhead)
    }
    #expect(events == [4, 6, 7])
    #expect(channel.isExhausted)
  }

  @Test
  internal func cancellationStopsBeforeTheNextBodyChunk() {
    let script = Script(signature: false)
    let channel = ScriptedChannel(script.commands + [("00B0820004", "750501029000")])
    #expect(throws: CancellationError.self) {
      try CardOperations(channel: channel).readTravelFiles(
        selection: .portrait, expectedSecurityObject: nil
      ) { _ in
        throw CancellationError()
      }
    }
    #expect(channel.isExhausted)
  }

  @Test
  internal func checksRemainLocalForEachSelection() {
    let inventory = DataGroupInventory(dataGroups: [.dg1, .dg2, .dg7, .dg11, .dg12, .dg14, .dg15])
    #expect(TravelDocumentSelection.images.files(in: inventory) == [.dg2, .dg7, .dg14, .dg15])
    #expect(TravelDocumentSelection().files(in: inventory) == [.dg14, .dg15])
    #expect(
      TravelDocumentSelection.all.files(in: inventory) == [.dg2, .dg7, .dg11, .dg12, .dg14, .dg15])
  }

  @Test
  internal func shortChunksNeverCountAHeaderTwice() throws {
    let script = Script(signature: true)
    let channel = ScriptedChannel(
      script.commands + [
        ("00B0820004", "750501029000"), ("00B0870004", "670311129000"),
        ("00B0820403", "039000"), ("00B0000502", "04059000"), ("00B0870401", "139000"),
      ])
    var events: [TravelDocumentProgress] = []
    let result = try CardOperations(channel: channel).readTravelFiles(
      selection: .images, expectedSecurityObject: nil
    ) { event in
      events.append(event)
    }
    #expect(result.integrity.matchedGroups == [.dg1, .dg2, .dg7])
    let total = script.overhead + 12
    #expect(events.map(\.accepted) == [8, 9, 11, 12].map { script.overhead + $0 })
    #expect(events.allSatisfy { $0.total == total && $0.percentage == 100 * $0.accepted / total })
    #expect(events.dropLast().allSatisfy { $0.percentage < 100 })
    #expect(events.last?.percentage == 100)
    #expect(channel.isExhausted)
  }

  @Test
  internal func absentOrUnrequestedSignatureHasNoProbeOrWeight() throws {
    for listed in [true, false] {
      let script = Script(signature: listed)
      let channel = ScriptedChannel(
        script.commands + [("00B0820004", "750501029000"), ("00B0820403", "0304059000")])
      let files = try CardOperations(channel: channel).readTravelFiles(
        selection: listed ? .portrait : .images, expectedSecurityObject: nil
      ) { event in
        #expect(event.total == script.overhead + 7)
      }
      #expect(files.groups[.dg7] == nil)
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func noPortraitRequested() throws {
    let script = Script(signature: true)
    let channel = ScriptedChannel(
      script.commands + [("00B0870004", "670311129000"), ("00B0870401", "139000")])
    let files = try CardOperations(channel: channel).readTravelFiles(
      selection: .signature, expectedSecurityObject: nil
    ) {
      event in
      #expect(event.total == script.overhead + 5)
    }
    #expect(files.groups[.dg2] == nil)
    #expect(channel.isExhausted)
  }

  @Test
  internal func interruptedFilesNeverReportCompletion() {
    let script = Script(signature: false)
    for reply in ["036282", "9000", "030405069000", "6A82"] {
      let channel = ScriptedChannel(
        script.commands + [("00B0820004", "750501029000"), ("00B0820403", reply)])
      #expect(throws: CardOperationError.self) {
        try CardOperations(channel: channel).readTravelFiles(
          selection: .all, expectedSecurityObject: nil
        ) { event in
          #expect(event.percentage < 100)
        }
      }
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func invalidHeadersNeverStartTheMeter() {
    let script = Script(signature: false)
    for reply in ["758001029000", "7582FFFF9000", "750001029000", "750501026282"] {
      let channel = ScriptedChannel(script.commands + [("00B0820004", reply)])
      #expect(throws: CardOperationError.malformedResponse) {
        try CardOperations(channel: channel).readTravelFiles(
          selection: .images, expectedSecurityObject: nil
        ) { _ in
          Issue.record("Meter started before determining total")
        }
      }
      #expect(channel.isExhausted)
    }
  }

  @Test
  internal func completeButCorruptFileCannotPublish() {
    let script = Script(signature: false)
    let channel = ScriptedChannel(
      script.commands + [("00B0820004", "750501029000"), ("00B0820403", "0304069000")])
    var last: TravelDocumentProgress?
    #expect(throws: CardOperationError.malformedResponse) {
      try CardOperations(channel: channel).readTravelFiles(
        selection: .images, expectedSecurityObject: nil
      ) { last = $0 }
    }
    #expect(last?.percentage == 100)
    #expect(channel.isExhausted)
  }
}
