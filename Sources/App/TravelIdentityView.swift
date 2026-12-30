// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// A private image read whose lifetime ends with this presentation.
  internal struct TravelIdentityView: View {
    private enum Layout {
      static let sampleSize: CGFloat = 120
    }

    /// Virtual travel details have no chip or biometric data.
    private struct SampleImages: View {
      @Binding var samples: TravelDocumentMedia

      var body: some View {
        let name = DemoMode.shared.holderName.split(separator: " ", maxSplits: 1)
        let details = TravelDocumentPresentation(values: [
          .surname: name.first.map(String.init) ?? "",
          .givenNames: name.dropFirst().joined(separator: " "),
          .dateOfBirth: "2000-02-01", .personalNumber: "TEST",
          .documentType: "TD1", .documentNumber: "SPECIMEN",
          .dateOfExpiry: "2030-10-09",
        ])
        TravelDocumentPage(details: details, media: samples, loading: false, load: load) {
          EmptyView()
        }
      }

      private func load(_ item: TravelDocumentMedia.Item) {
        let symbol = item == .portrait ? "person.crop.rectangle" : "signature"
        samples.receive(TravelIdentityView.sample(symbol), for: item)
      }
    }

    #if REFINEID_LOCAL_CARD
      internal struct VirtualTravel: View {
        internal let card: VirtualIDCard.CardState
        @State private var accepted = false
        @State private var refused = false
        @State private var samples = TravelDocumentMedia(pending: [.portrait, .signature])

        internal var body: some View {
          if accepted, card.profile == .finnishCitizen, card.cardPresent,
            card.transport == .nearField
          {
            SampleImages(samples: $samples)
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
            } else if case .demonstration(_, let nearField) = identity.source,
              !nearField || opening.showingSample
            {
              SampleImages(samples: $opening.samples)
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
      .task {
        guard identity.isCurrent, phase == .active else { return }
        if case .reader(let tab, _) = identity.source {
          model.applyAttachedSlots([tab], preferredSlotName: tab.slotName)
          await model.readWithStoredCanIfAvailable()
          ready = !Task.isCancelled && identity.isCurrent
        }
      }
      .onChange(of: DocumentRegistry.shared.sessionRoute) { _, _ in close() }
      .onChange(of: demo.sourceID) { _, _ in close() }
      .onChange(of: phase) { _, current in
        if current != .active { close() }
      }
      .onDisappear { model.clearAll() }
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
        case .demonstration:
          readButton { opening.showingSample = true }
        case .nameOnly:
          EmptyView()
        }
      }
    }

    internal init(opening: TravelIdentityPresentation) {
      self.opening = opening
      model = opening.model
    }

    /// The virtual card has no biometric data.
    ///
    /// Use recognizable sample symbols.
    private static func sample(_ symbol: String) -> TravelDocumentImage? {
      let configuration = UIImage.SymbolConfiguration(pointSize: Layout.sampleSize)
      guard let icon = UIImage(systemName: symbol, withConfiguration: configuration) else {
        return nil
      }
      let data = UIGraphicsImageRenderer(size: icon.size).jpegData(withCompressionQuality: 1) {
        context in
        UIColor.white.setFill()
        context.fill(CGRect(origin: .zero, size: icon.size))
        icon.withTintColor(.systemBlue, renderingMode: .alwaysOriginal).draw(at: .zero)
      }
      return TravelDocumentImage.extract(from: data)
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
      opening.showingSample = false
      dismiss()
    }

  }
#endif
