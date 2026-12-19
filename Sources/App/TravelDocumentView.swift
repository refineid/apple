// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Interactive screen for reading ICAO Doc 9303 travel document (`eMRTD`) data
/// from FINEID identity cards and Finnish biometric passports via CAN.
///
/// Clears all volatile credentials, MRZ text, and biometric images when closed
/// or moved to the background.
internal struct TravelDocumentView: View {
  private enum Layout {
    static let macMinWidth: CGFloat = 520
    static let macMinHeight: CGFloat = 420
  }

  @ObservedObject private var model = TravelDocumentModel.shared
  @State private var canRefused = false
  @Environment(\.scenePhase)
  private var scenePhase

  internal var body: some View {
    Form {
      if let document = model.document {
        TravelDocumentResultSection(document: document)
        Section {
          Button(String(localized: "Clear")) {
            canRefused = false
            model.clearResult()
          }
          .accessibilityIdentifier("clearTravelDocumentButton")
        }
      } else {
        accessSection
        if let failure = model.failureMessage {
          Section {
            CredentialOutcomeText(message: failure, tone: .failure)
              .accessibilityIdentifier("travelDocumentFailure")
          }
        }
      }
    }
    .formStyle(.grouped)
    #if os(macOS)
      .frame(minWidth: Layout.macMinWidth, minHeight: Layout.macMinHeight)
    #else
      .navigationTitle(String(localized: "Travel Document"))
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .onDisappear {
      model.clearAll()
    }
    .onChange(of: scenePhase) { _, phase in
      #if os(iOS)
        if phase != .active {
          model.clearAll()
        }
      #else
        _ = phase
      #endif
    }
  }

  @ViewBuilder private var accessSection: some View {
    Section {
      #if os(macOS)
        macCanEntry
      #else
        iosCanEntry
      #endif
    }
  }

  #if os(macOS)
    @ViewBuilder private var macCanEntry: some View {
      if model.isReading {
        HStack {
          ProgressView()
            .controlSize(.small)
          Spacer()
        }
      } else {
        CodeBoxesField(
          label: String(localized: "Card Access Number (CAN)"),
          identifier: "travelDocumentCanField",
          caption: "CAN",
          length: CardAccessNumber.digitCount,
          groupSize: nil,
          text: $model.cardAccessNumber,
          refused: $canRefused,
          filter: LimitedDigits.cardAccessNumber,
          onComplete: { _ in
            model.read()
          },
          onSubmit: {
            model.read()
          }
        )
      }
    }
  #else
    @ViewBuilder private var iosCanEntry: some View {
      TextField(
        String(localized: "Card Access Number (CAN)"),
        text: $model.cardAccessNumber
      )
      .keyboardType(.numberPad)
      .autocorrectionDisabled()
      .disabled(model.isReading)
      .accessibilityIdentifier("travelDocumentCanField")
      .onValueChange(of: model.cardAccessNumber) { typed in
        model.cardAccessNumber = LimitedDigits.cardAccessNumber(typed)
      }

      Button {
        canRefused = false
        model.read()
      } label: {
        if model.isReading {
          ProgressView()
            .controlSize(.small)
        } else {
          Text(String(localized: "Read"))
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(!model.canRead)
      .accessibilityIdentifier("readTravelDocumentButton")
    }
  #endif
}
