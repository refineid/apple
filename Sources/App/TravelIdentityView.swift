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
                CardAccessEntry(identifier: "travelDocumentCanField") {
                  number in
                  let expected = CardAccessNumber(digits: card.cardAccessNumber)
                  accepted = number.refusalFingerprint == expected?.refusalFingerprint
                  refused = !accepted
                }
                if refused {
                  Text(TravelDocumentReader.ReadError.accessKeyRejected.localizedDescription)
                }
              }
            }
          }
        }
      }
    #endif

    private static let formWidth: CGFloat = 460
    private let identity: TravelIdentity
    private let onRemove: (() -> Void)?
    @Environment(\.scenePhase)
    private var phase
    @StateObject private var model: TravelDocumentModel
    @State private var ready = false

    internal var body: some View {
      ZStack {
        if phase == .active, identity.isCurrent {
          if let summary = identity.summary ?? model.document.map(TravelSummary.verified) {
            TravelDocumentPage(details: summary.details, media: summary.media, includeName: false) {
              heading(summary.details.heading)
            }
          } else {
            ScrollView {
              VStack {
                if let onRemove {
                  CardIdentitySection(holder: identity.name, onRemove: onRemove)
                } else {
                  TravelIdentityRow(name: identity.name, isReader: true).homeIdentity()
                }
                content
                if let failure = model.failureMessage {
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
        guard phase == .active, identity.isCurrent, identity.summary == nil,
          case .reader(let tab, _) = identity.source
        else { return }
        let lifetime = model.lifetime
        model.applyAttachedSlots([tab], preferredSlotName: tab.slotName)
        await model.readWithStoredCanIfAvailable()
        guard !Task.isCancelled, identity.isCurrent, lifetime == model.lifetime else { return }
        ready = true
      }
      .onChange(of: phase) { _, current in
        if current != .active { clear() }
      }
      .onDisappear {
        // Opening Files must not repeat a failed automatic read on return.
        if model.isReading || !identity.isCurrent { clear() }
      }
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

    internal init(identity: TravelIdentity, onRemove: (() -> Void)?) {
      self.identity = identity
      self.onRemove = onRemove
      _model = StateObject(
        wrappedValue: TravelDocumentModel(expectedCertificate: identity.leaf, registry: .shared))
    }

    private func heading(_ title: String) -> some View {
      Text(verbatim: title.isEmpty ? identity.name : title)
        .font(.title2)
        .multilineTextAlignment(.center)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(onRemove == nil ? "readerCardHolder" : "identityStatus")
        .padding(.horizontal, onRemove == nil ? 0 : CardIdentitySection.Layout.tapTargetSide)
        .overlay(alignment: .trailing) {
          if let onRemove {
            CardIdentitySection(holder: identity.name, onRemove: onRemove).removeButton
          }
        }
    }

    private func clear() {
      ready = false
      model.clearAll()
    }

    private func accessField(_ tab: TravelTab) -> some View {
      CardAccessEntry(identifier: "travelDocumentCanField", focusOnAppear: false) { access in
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
