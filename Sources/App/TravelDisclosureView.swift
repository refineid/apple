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
    @State private var entering = false

    internal var body: some View {
      VStack {
        Text(verbatim: prompt.device).font(.headline)
        ViewThatFits(in: .vertical) {
          requestedFields
          ScrollView { requestedFields }
        }
        if entering {
          Text(verbatim: "CAN")
          accessField
        }
        HStack {
          Button("Cancel", role: .cancel) {
            number = ""
            TravelDisclosure.shared.resolve(prompt.identifier, allow: false, entered: nil)
          }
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
        }
      }
      .padding()
      .privacySensitive()
      .task { await disclosure.appeared(prompt) }
      .onDisappear { number = "" }
      #if os(iOS)
        .presentationDetents([.large])
      #endif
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
          number = ""
          TravelDisclosure.shared.resolve(
            prompt.identifier, allow: true, entered: CardAccessNumber(digits: typed))
        })
      #if os(iOS)
        field.keyboardType = .numberPad
      #endif
      return field
    }
  }
#endif
