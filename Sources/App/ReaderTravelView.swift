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
        CardAccessEntry(identifier: "travelDocumentCanField", correction: model.canCorrection) {
          access in
          guard readyForEntry, scenePhase == .active, model.slots == [tab],
            model.accessTarget?.document == tab.documentID,
            DocumentRegistry.shared.bindings[tab.slotName] == tab.documentID
          else { return }
          model.read(access: access)
        }
        .id(tab.documentID)
        if model.canCorrection == nil, let failure = model.failureMessage {
          CredentialOutcomeText(message: failure, tone: .failure)
            .accessibilityIdentifier("travelDocumentFailure")
        }
      }
      .padding()
    }

    private func clear() {
      readyForEntry = false
      model.clearAll()
    }
  }
#endif
