// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
@MainActor
internal struct TravelDocumentAccessTests {
  @Test("An access field expires on tab change, replacement or closing the view")
  internal func fieldBelongsToOneSelection() throws {
    let model = TravelDocumentModel()
    func tab(_ name: String) -> TravelTab {
      TravelTab(
        documentID: DocumentID(), slotName: name, title: name,
        isContactless: false, supportsCanTravelDocument: true)
    }
    let first = tab("First")
    let second = tab("Second")
    let live = [first.slotName: first.documentID, second.slotName: second.documentID]
    model.applyAttachedSlots([first, second], preferredSlotName: first.slotName)
    let original = try #require(model.accessTarget(in: live, nearField: false))
    model.selectedSlotName = second.slotName
    #expect(model.accessTarget(in: live, nearField: false) != original)
    let replacement = tab(first.slotName)
    model.applyAttachedSlots([replacement], preferredSlotName: first.slotName)
    let insertion = [replacement.slotName: replacement.documentID]
    #expect(model.accessTarget(in: insertion, nearField: false) != original)
    model.clearAll()
    let phone = try #require(model.accessTarget(in: [:], nearField: true))
    model.clearAll()
    #expect(model.accessTarget(in: [:], nearField: true) != phone)
  }

  @Test("CAN entry requires this exact local insertion or an available local NFC antenna")
  internal func onlyLocalInsertionOwnsAccessEntry() {
    let model = TravelDocumentModel()
    let tab = TravelTab(
      documentID: DocumentID(), slotName: "Reader", title: "Reader",
      isContactless: false, supportsCanTravelDocument: true)
    let local = [tab.slotName: tab.documentID]
    #expect(!model.hasLocalTarget(in: [:], nearField: false))
    #expect(!model.hasLocalTarget(in: local, nearField: false))
    #expect(model.hasLocalTarget(in: [:], nearField: true))
    #expect(!model.hasLocalTarget(in: local, nearField: true))
    model.applyAttachedSlots([tab], preferredSlotName: nil)
    #expect(model.hasLocalTarget(in: local, nearField: false))
    #expect(model.hasLocalTarget(in: local, nearField: true))
    #expect(!model.hasLocalTarget(in: [:], nearField: true))
    #expect(!model.hasLocalTarget(in: [tab.slotName: DocumentID()], nearField: true))
    #expect(!model.hasLocalTarget(in: [:], nearField: false))
    #expect(!model.hasLocalTarget(in: [tab.slotName: DocumentID()], nearField: false))
    #expect(!model.hasLocalTarget(in: ["Other": tab.documentID], nearField: false))
    model.clearAll()
    #expect(!model.hasLocalTarget(in: [:], nearField: false))
    #expect(!model.hasLocalTarget(in: local, nearField: false))
  }
}
