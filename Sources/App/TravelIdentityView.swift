// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import SwiftUI

  /// A private image read whose lifetime ends with this presentation.
  internal struct TravelIdentityView: View {
    private enum Layout {
      static let portraitSize: CGFloat = 88
      static let waveSize: CGFloat = 32
      static let sampleSize: CGFloat = 120
    }

    private let identity: TravelIdentity
    @Environment(\.dismiss)
    private var dismiss
    @Environment(\.scenePhase)
    private var phase
    @ObservedObject private var demo = DemoMode.shared
    @StateObject private var model: TravelDocumentModel
    @State private var showSample = false
    @State private var ready = false

    internal var body: some View {
      NavigationStack {
        Form {
          if phase == .active, identity.isCurrent {
            Text(verbatim: identity.name)
              .font(.headline)
              .accessibilityIdentifier("travelIdentityName")
            content
            if let failure = model.failureMessage {
              CredentialOutcomeText(message: failure, tone: .failure)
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
      if let document = model.document {
        TravelDocumentImages(
          portrait: document.faceImage, signature: document.signatureImage, mrz: nil)
      } else if model.isReading {
        TravelDocumentMeter(percentage: model.percentage)
      } else {
        switch identity.source {
        #if REFINEID_LOCAL_CARD
          case .antenna(let selection):
            portraitButton {
              guard selection.isCurrent, let number = CardCredentialStore.cardAccessNumber(),
                selection.isCurrent
              else { return }
              model.read(access: number)
            }
        #endif
        case .reader(let tab, _):
          if ready {
            accessField(tab)
          } else {
            TravelDocumentMeter(percentage: nil)
          }
        case .demonstration(_, let nearField):
          if nearField, !showSample {
            portraitButton { showSample = true }
          } else {
            TravelDocumentImages(
              portrait: Self.sample("person.crop.rectangle"),
              signature: Self.sample("signature"), mrz: nil)
          }
        case .nameOnly:
          EmptyView()
        }
      }
    }

    internal init(identity: TravelIdentity) {
      self.identity = identity
      switch identity.source {
      #if REFINEID_LOCAL_CARD
        case .antenna(let selected):
          _model = StateObject(
            wrappedValue: TravelDocumentModel(
              expectedCertificate: selected.registration.certificate))
      #endif
      case .reader(_, let certificate):
        _model = StateObject(wrappedValue: TravelDocumentModel(expectedCertificate: certificate))
      case .nameOnly, .demonstration:
        _model = StateObject(wrappedValue: TravelDocumentModel())
      }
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
        filter: ReaderTravelView.acceptedDigits,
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

    private func portraitButton(action: @escaping () -> Void) -> some View {
      Button(action: action) {
        Image(systemName: "person.crop.rectangle.portrait")
          .font(.system(size: Layout.portraitSize, weight: .thin))
          .overlay(alignment: .bottomTrailing) {
            Image(systemName: "wave.3.right.circle.fill")
              .font(.system(size: Layout.waveSize))
              .background(.background, in: Circle())
          }
          .frame(maxWidth: .infinity)
          .padding()
      }
      .accessibilityLabel("Read Identity Card")
      .accessibilityIdentifier("readIdentityImages")
    }

    private func close() {
      model.clearAll()
      showSample = false
      dismiss()
    }

  }
#endif
