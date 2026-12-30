// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import SwiftUI

  /// One private travel session per reader insertion.
  internal struct ReaderTravelView: View {
    internal let tab: TravelTab
    @Environment(\.scenePhase)
    private var scenePhase
    @StateObject private var model = TravelDocumentModel()
    @State private var number = ""
    @State private var readyForEntry = false

    internal var body: some View {
      ZStack {
        if scenePhase == .active, DocumentRegistry.shared.bindings[tab.slotName] == tab.documentID,
          let document = model.document
        {
          TravelDocumentResultSection(document: document, model: model)
        } else if model.isReading {
          TravelDocumentMeter(percentage: model.percentage)
        } else if scenePhase == .active, readyForEntry,
          DocumentRegistry.shared.bindings[tab.slotName] == tab.documentID
        {
          if model.hasReaderAccess {
            TravelDocumentResultSection.ReaderRetry(model: model)
              .onAppear { number = "" }
          } else {
            accessField
          }
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .task(id: scenePhase) {
        guard scenePhase == .active, !Task.isCancelled else { return }
        let lifetime = model.lifetime
        model.applyAttachedSlots([tab], preferredSlotName: tab.slotName)
        await model.readWithStoredCanIfAvailable()
        guard !Task.isCancelled, lifetime == model.lifetime else { return }
        readyForEntry = true
      }
      .onDisappear { clear() }
      .onChange(of: scenePhase) { _, phase in
        if phase != .active { clear() }
      }
    }

    private var accessField: some View {
      VStack {
        Text(verbatim: "CAN")
          .accessibilityHidden(true)
        CodeBoxesField(
          label: String(localized: "Card Access Number (CAN)"),
          identifier: "travelDocumentCanField",
          caption: nil,
          length: CardAccessNumber.digitCount,
          groupSize: nil,
          concealed: true,
          text: $number,
          refused: .constant(false),
          filter: LimitedDigits.travelAccessNumber,
          onComplete: submit,
          keyboardType: .numberPad
        )
        .textContentType(.none)
        .fixedSize(horizontal: false, vertical: true)
        if let failure = model.failureMessage {
          CredentialOutcomeText(message: failure, tone: .failure)
            .accessibilityIdentifier("travelDocumentFailure")
        }
      }
      .padding()
    }

    private func submit(_ typed: String) {
      number = ""
      guard readyForEntry, scenePhase == .active, model.slots == [tab],
        DocumentRegistry.shared.bindings[tab.slotName] == tab.documentID,
        let access = CardAccessNumber(digits: typed)
      else { return }
      model.read(access: access)
    }

    private func clear() {
      number = ""
      readyForEntry = false
      model.clearAll()
    }
  }
#endif
