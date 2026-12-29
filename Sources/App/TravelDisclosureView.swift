// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD && REFINEID_LOCAL_CARD
  import CardCore
  import RappEngine
  import SwiftUI

  internal struct TravelDisclosureView: View {
    internal let prompt: TravelDisclosure.Prompt
    @ObservedObject private var disclosure = TravelDisclosure.shared
    @State private var number = ""
    @Environment(\.scenePhase)
    private var phase

    internal var body: some View {
      VStack {
        Text("Share with \(prompt.device)").font(.headline)
        ViewThatFits(in: .vertical) {
          requestedFields
          ScrollView { requestedFields }
        }
        if case .withImages = prompt.sharing {
          Text(
            "Share photo and signature on request during this session while the card stays in the reader."
          )
          .multilineTextAlignment(.center)
          .padding(.top)
        }
        response
        #if os(macOS)
          Button("Cancel", role: .cancel, action: cancel)
        #else
          if prompt.automatic {
            Button("Cancel", role: .cancel, action: cancel)
          }
        #endif
      }
      .padding()
      .privacySensitive()
      .task { await disclosure.appeared(prompt) }
      .onDisappear { number = "" }
      #if os(iOS)
        .presentationDetents([.large])
        .presentationCompactAdaptation(.none)
        .presentationDragIndicator(.visible)
        .accessibilityAction(.escape, cancel)
      #endif
    }

    @ViewBuilder private var response: some View {
      if prompt.automatic {
        TravelDocumentMeter(percentage: disclosure.percentage)
      } else if prompt.hasAccess {
        Button("Share") {
          guard phase == .active else { return }
          disclosure.resolve(prompt.identifier, allow: true, entered: nil)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!disclosure.ready)
      } else if disclosure.ready, phase == .active {
        Text(verbatim: "CAN").accessibilityHidden(true)
        accessField
      }
    }

    private var requestedFields: some View {
      VStack {
        ForEach(prompt.labels, id: \.self) { Text(verbatim: $0) }
      }
      .fixedSize(horizontal: false, vertical: true)
    }

    private var accessField: some View {
      var field = CodeBoxesField(
        label: String(localized: "Card Access Number (CAN)"),
        identifier: "travelDisclosureCAN", caption: nil, length: CardAccessNumber.digitCount,
        groupSize: nil, concealed: true, text: $number, refused: .constant(false),
        filter: LimitedDigits.travelAccessNumber,
        onComplete: { typed in
          number = ""
          guard phase == .active, let access = CardAccessNumber(digits: typed) else { return }
          disclosure.resolve(prompt.identifier, allow: true, entered: access)
        })
      #if os(iOS)
        field.keyboardType = .numberPad
        return
          field
          .textContentType(.none)
          .fixedSize(horizontal: false, vertical: true)
      #else
        return field
      #endif
    }

    private func cancel() {
      number = ""
      disclosure.resolve(prompt.identifier, allow: false, entered: nil)
    }
  }
#endif
