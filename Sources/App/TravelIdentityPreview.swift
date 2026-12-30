// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// A connected card with proven access can load silently.
  ///
  /// A saved name alone never starts a new Core NFC session.
  internal struct TravelIdentityPreview: View {
    internal let identity: TravelIdentity
    @State private var save = TravelDocumentSave()
    @Environment(\.scenePhase)
    private var phase

    internal var body: some View {
      if phase == .active, let summary = identity.summary {
        TravelDocumentImages(
          media: summary.media, details: summary.details, includeName: false, save: $save
        )
        .travelImageExporter($save)
      } else if phase == .active, case .reader(let tab, let certificate) = identity.source,
        identity.isCurrent,
        let attachment = DocumentRegistry.shared.travelAttachment(
          for: .readerSlot(tab.slotName, tab.documentID)), attachment.accessNumber != nil
      {
        Color.clear
          .frame(height: 0)
          .accessibilityHidden(true)
          .task(id: tab.documentID) {
            let model = TravelDocumentModel(expectedCertificate: certificate)
            model.applyAttachedSlots([tab], preferredSlotName: tab.slotName)
            await model.readWithStoredCanIfAvailable()
          }
      }
    }
  }
#endif
