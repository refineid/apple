// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// The identity and its verified travel data share one place on home.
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
                CardAccessEntry(
                  identifier: "travelDocumentCanField",
                  correction: refused ? TravelDocumentModel.Failure.incorrectCAN.text : nil
                ) {
                  number in
                  let expected = CardAccessNumber(digits: card.cardAccessNumber)
                  accepted = number.refusalFingerprint == expected?.refusalFingerprint
                  refused = !accepted
                }
              }
            }
          }
        }
      }
    #endif

    private static let formWidth: CGFloat = 460
    private let identity: TravelIdentity
    @Environment(\.scenePhase)
    private var phase
    @StateObject private var model: TravelDocumentModel
    @State private var ready = false

    internal var body: some View {
      ZStack {
        if phase == .active, identity.isCurrent, model.expectedCertificate == identity.leaf {
          if let summary = visibleSummary {
            TravelDocumentPage(details: summary.details, media: summary.media, includeName: false) {
              heading
            }
          } else {
            ScrollView {
              VStack {
                heading
                content
                if model.canCorrection == nil, let failure = model.failureMessage {
                  CredentialOutcomeText(message: failure, tone: .failure)
                    .accessibilityIdentifier("travelDocumentFailure")
                }
              }
              .frame(maxWidth: Self.formWidth)
              .padding()
              .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollDismissesKeyboard(.interactively)
          }
        }
      }
      .privacySensitive()
      .task(id: phase) {
        guard phase == .active, identity.isCurrent, model.expectedCertificate == identity.leaf,
          case .reader(let tab, _) = identity.source
        else { return }
        let lifetime = model.lifetime
        model.applyAttachedSlots([tab], preferredSlotName: tab.slotName)
        if identity.summary == nil { await model.readWithStoredCanIfAvailable() }
        guard !Task.isCancelled, identity.isCurrent, lifetime == model.lifetime else { return }
        ready = true
      }
      .onChange(of: phase) { _, current in
        // The system scan sheet can take focus before the card arrives.
        // Hide home while inactive, but let this read finish under the sheet.
        if current == .active {
          rememberPreview()
        } else {
          ready = false
          model.resignIdentity(backgrounded: current == .background)
        }
      }
      .onDisappear {
        // Opening Files must not repeat a failed automatic read on return.
        if model.isReading || !identity.isCurrent { clear() }
      }
      #if REFINEID_LOCAL_CARD
        .onChange(of: model.document) { _, _ in rememberPreview() }
      #endif
    }

    private var visibleSummary: TravelSummary? {
      if let summary = identity.summary { return summary }
      if case .reader = identity.source, !model.hasReaderAccess { return nil }
      return model.document.map(TravelSummary.verified)
    }

    private var heading: some View {
      TravelIdentityRow(name: identity.name, identifier: headingIdentifier)
    }

    private var headingIdentifier: String {
      switch identity.source {
      case .reader, .demonstration(_, nearField: false):
        "readerCardHolder"
      default:
        "identityStatus"
      }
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

    internal init(identity: TravelIdentity) {
      self.identity = identity
      _model = StateObject(
        wrappedValue: TravelDocumentModel(expectedCertificate: identity.leaf, registry: .shared))
    }

    private func rememberPreview() {
      #if REFINEID_LOCAL_CARD
        if case .antenna(let selection) = identity.source, let document = model.document,
          phase == .active, selection.isCurrent, model.expectedCertificate == identity.leaf
        {
          AntennaTravelCache.shared.remember(document, for: selection)
        }
      #endif
    }

    private func clear() {
      ready = false
      model.clearAll()
    }

    private func accessField(_ tab: TravelTab) -> some View {
      CardAccessEntry(
        identifier: "travelDocumentCanField", focusOnAppear: false,
        correction: model.canCorrection
      ) { access in
        guard identity.isCurrent, phase == .active, ready, model.slots == [tab],
          model.accessTarget?.document == tab.documentID
        else { return }
        model.read(access: access)
      }
      .id(tab.documentID)
    }

    private func readButton(action: @escaping () -> Void) -> some View {
      Button("Read Identity Card", action: action)
        .buttonStyle(.glass)
        .accessibilityIdentifier("readIdentityDetails")
    }

  }
#endif
