// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import HardwareHarnessLib
import Testing

@Suite("HarnessReaderInventory")
internal struct HarnessReaderInventoryTests {
  private static let contactThalesAtr = Data([
    0x3B, 0x7F, 0x96, 0x00, 0x00, 0x80, 0x31, 0xB8,
    0x65, 0xB0, 0x85, 0x05, 0x00, 0x11, 0x12, 0x24,
    0x60, 0x82, 0x90, 0x00,
  ])

  private static let contactlessThalesAtr = Data([
    0x3B, 0x8F, 0x80, 0x01, 0x80, 0x31, 0xB8, 0x65,
    0xB0, 0x85, 0x05, 0x00, 0x11, 0x12, 0x24, 0x60,
    0x82, 0x90, 0x00, 0x22,
  ])

  @Test("Selects contact and NFC slots distinctly and respects substring filter")
  internal func selectsByInterfaceAndFilter() throws {
    let observations = [
      ReaderSlotObservation(
        name: "ACS ACR1581 1S Dual Reader ICC",
        state: .validCard,
        answerToReset: Self.contactThalesAtr
      ),
      ReaderSlotObservation(
        name: "ACS ACR1581 1S Dual Reader PICC",
        state: .validCard,
        answerToReset: Self.contactlessThalesAtr
      ),
    ]

    let contact = try HarnessReaderInventory.selectSlot(
      from: observations,
      interface: .contact,
      slotFilter: nil
    )
    #expect(contact.name.contains("ICC"))

    let nfc = try HarnessReaderInventory.selectSlot(
      from: observations,
      interface: .nfc,
      slotFilter: "acr1581"
    )
    #expect(nfc.name.contains("PICC"))
  }

  @Test("Surfaces mute card diagnosis distinctly from empty readers")
  internal func surfacesMuteCardDiagnosis() {
    let observations = [
      ReaderSlotObservation(
        name: "ACS ACR1581 1S Dual Reader ICC",
        state: .muteCard,
        answerToReset: nil
      ),
      ReaderSlotObservation(
        name: "ACS ACR1581 1S Dual Reader PICC",
        state: .empty,
        answerToReset: nil
      ),
    ]

    #expect(throws: HarnessError.muteCard(readers: ["ACS ACR1581 1S Dual Reader ICC"])) {
      _ = try HarnessReaderInventory.selectSlot(
        from: observations,
        interface: .contact,
        slotFilter: nil
      )
    }

    let summary = HarnessReaderInventory.formatSummary(observations)
    #expect(summary.contains("MUTE"))
    #expect(summary.contains("did not answer reset"))
  }
}
