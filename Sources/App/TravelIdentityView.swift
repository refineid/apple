// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// A private image read whose lifetime ends with this presentation.
  internal struct TravelIdentityView: View {
    #if REFINEID_LOCAL_CARD
      internal struct VirtualTravel: View {
        internal let card: VirtualIDCard.CardState
        @State private var accepted = false
        @State private var refused = false

        internal var body: some View {
          if accepted, card.profile == .finnishCitizen, card.cardPresent,
            card.transport == .nearField
          {
            TravelSummary.sample.page
          } else {
            Form {
              if card.profile != .finnishCitizen {
                Text("This card has no travel document data.")
              } else if !card.cardPresent || card.transport != .nearField {
                Text(TravelDocumentReader.ReadError.noCardPresent.localizedDescription)
              } else {
                SetupAuthenticationView.travelEntry(identifier: "travelDocumentCanField") {
                  number in
                  let expected = CardAccessNumber(digits: card.cardAccessNumber)
                  accepted = number.refusalFingerprint == expected?.refusalFingerprint
                  refused = !accepted
                }
                .listRowInsets(EdgeInsets())
                if refused {
                  Text(TravelDocumentReader.ReadError.accessKeyRejected.localizedDescription)
                }
              }
            }
          }
        }
      }
    #endif

    @Bindable private var opening: TravelIdentityPresentation
    @Environment(\.dismiss)
    private var dismiss
    @Environment(\.scenePhase)
    private var phase
    @ObservedObject private var demo = DemoMode.shared
    @ObservedObject private var model: TravelDocumentModel
    @State private var ready = false

    private var identity: TravelIdentity { opening.identity }

    internal var body: some View {
      NavigationStack {
        Group {
          if phase == .active, identity.isCurrent {
            if let document = model.document {
              TravelDocumentResultSection(document: document, model: model)
            } else if let summary = identity.summary {
              summary.page
            } else {
              Form {
                Text(verbatim: identity.name)
                  .font(.headline)
                  .accessibilityIdentifier("travelIdentityName")
                content
                if let failure = model.failureMessage {
                  CredentialOutcomeText(message: failure, tone: .failure)
                }
              }
            }
          }
        }
        .privacySensitive()
        .navigationTitle("Identity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { close() }
              .accessibilityIdentifier("closeTravelIdentity")
          }
        }
      }
      .environment(\.travelSummaryOnly, false)
      .task {
        guard identity.isCurrent, phase == .active else { return }
        if case .reader(let tab, _) = identity.source {
          model.applyAttachedSlots([tab], preferredSlotName: tab.slotName)
          if identity.summary == nil { await model.readWithStoredCanIfAvailable() }
          ready = !Task.isCancelled && identity.isCurrent
          return
        }
        guard identity.summary == nil else { return }
        #if REFINEID_LOCAL_CARD
          if case .antenna(let selection) = identity.source,
            let number = TravelIdentity.accessNumber(for: selection)
          {
            model.read(access: number)
          }
        #endif
      }
      .onChange(of: DocumentRegistry.shared.sessionRoute) { _, _ in close() }
      .onChange(of: demo.sourceID) { _, _ in close() }
      .onChange(of: phase) { _, current in
        if current != .active { close() }
      }
      .onDisappear { model.clearAll() }
      #if REFINEID_LOCAL_CARD
        .onChange(of: model.document) { _, document in
          if case .antenna(let selection) = identity.source, let document,
            phase == .active, selection.isCurrent
          {
            AntennaTravelCache.shared.remember(document, for: selection)
          }
        }
      #endif
    }

    @ViewBuilder private var content: some View {
      if model.isReading {
        TravelDocumentMeter(percentage: model.percentage)
      } else {
        switch identity.source {
        #if REFINEID_LOCAL_CARD
          case .antenna(let selection):
            readButton {
              guard let number = TravelIdentity.accessNumber(for: selection) else { return }
              model.read(access: number)
            }
        #endif
        case .reader(let tab, _):
          if ready, model.hasReaderAccess {
            TravelDocumentResultSection.ReaderRetry(model: model)
          } else if ready {
            accessField(tab)
          } else {
            TravelDocumentMeter(percentage: nil)
          }
        case .demonstration, .nameOnly:
          EmptyView()
        }
      }
    }

    internal init(opening: TravelIdentityPresentation) {
      self.opening = opening
      model = opening.model
    }

    private func accessField(_ tab: TravelTab) -> some View {
      CodeBoxesField(
        label: String(localized: "Card Access Number (CAN)"),
        identifier: "travelDocumentCanField",
        caption: "CAN",
        length: CardAccessNumber.digitCount,
        groupSize: nil,
        concealed: true,
        text: $model.cardAccessNumber,
        refused: .constant(false),
        filter: LimitedDigits.travelAccessNumber,
        onComplete: { typed in
          model.cardAccessNumber = ""
          guard identity.isCurrent, phase == .active, model.slots == [tab],
            let access = CardAccessNumber(digits: typed)
          else { return }
          model.read(access: access)
        },
        keyboardType: .numberPad
      )
      .textContentType(.none)
    }

    private func readButton(action: @escaping () -> Void) -> some View {
      Button("Read Identity Card", action: action)
        .accessibilityIdentifier("readIdentityDetails")
    }

    private func close() {
      model.clearAll()
      dismiss()
    }

  }
#endif
