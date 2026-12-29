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
    #if os(iOS)
      private var entering: Bool { !prompt.hasAccess }
    #else
      @State private var entering = false
    #endif

    internal var body: some View {
      VStack {
        Text(verbatim: prompt.device).font(.headline)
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
        if prompt.automatic {
          TravelDocumentMeter(percentage: disclosure.percentage)
        }
        if entering {
          Text(verbatim: "CAN")
          accessField
        }
        actions
      }
      .padding()
      .privacySensitive()
      .task { await disclosure.appeared(prompt) }
      .onDisappear { number = "" }
      #if os(iOS)
        .presentationDetents([.large])
      #endif
    }

    private var actions: some View {
      HStack {
        Button("Cancel", role: .cancel) {
          number = ""
          TravelDisclosure.shared.resolve(prompt.identifier, allow: false, entered: nil)
        }
        #if os(iOS)
          if !prompt.automatic {
            Button("Share") {
              let access = CardAccessNumber(digits: number)
              number = ""
              disclosure.resolve(prompt.identifier, allow: true, entered: access)
            }
            .buttonStyle(.borderedProminent)
            .disabled(
              !disclosure.ready || (entering && number.count != CardAccessNumber.digitCount))
          }
        #else
          if !entering {
            Button("Share") {
              if prompt.hasAccess {
                TravelDisclosure.shared.resolve(prompt.identifier, allow: true, entered: nil)
              } else {
                entering = true
              }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!disclosure.ready)
          }
        #endif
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
        filter: { input in
          guard input.utf8.count <= CardAccessNumber.digitCount,
            input.allSatisfy({ $0.isASCII && $0.isNumber })
          else { return "" }
          return input
        },
        onComplete: { typed in
          #if os(macOS)
            number = ""
            TravelDisclosure.shared.resolve(
              prompt.identifier, allow: true, entered: CardAccessNumber(digits: typed))
          #endif
        })
      #if os(iOS)
        field.keyboardType = .numberPad
      #endif
      return field
    }
  }
#endif
