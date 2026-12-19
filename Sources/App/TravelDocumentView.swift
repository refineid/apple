// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Interactive screen for reading ICAO Doc 9303 travel document (`eMRTD`) data
/// from FINEID identity cards and Finnish biometric passports via CAN.
///
/// Reuses any CAN already known for a card on the NFC reader automatically, and
/// clears all volatile credentials, MRZ text, and biometric images when closed
/// or moved to the background.
internal struct TravelDocumentView: View {
  private enum Layout {
    static let macWidth: CGFloat = 520
    static let spinnerSpacing: CGFloat = 8
  }

  @ObservedObject private var model = TravelDocumentModel.shared
  @ObservedObject private var cardPresence = CardPresence.shared
  @State private var canRefused = false
  @Environment(\.scenePhase)
  private var scenePhase

  internal var body: some View {
    Form {
      if let document = model.document {
        TravelDocumentResultSection(document: document)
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
      .scrollDisabled(true)
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: Layout.macWidth)
    #else
      .navigationTitle(String(localized: "Travel Document"))
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .task {
      await model.readWithStoredCanIfAvailable()
    }
    .onChange(of: cardPresence.isCardPresent) { wasPresent, isPresent in
      if wasPresent, !isPresent {
        canRefused = false
        model.clearAll()
      }
    }
    .onChange(of: cardPresence.readerCardInsertionGeneration) { _, _ in
      canRefused = false
      model.clearAll()
    }
    .onChange(of: cardPresence.isReaderCardReady) { wasReady, isReady in
      guard !wasReady, isReady, model.document == nil, !model.hasAttemptedAutoRead else { return }
      Task {
        await model.readWithStoredCanIfAvailable()
      }
    }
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
        HStack(spacing: Layout.spinnerSpacing) {
          ProgressView()
            .controlSize(.small)
          Text(String(localized: "Reading travel document…"))
            .foregroundStyle(.secondary)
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
      if model.isReading {
        HStack(spacing: Layout.spinnerSpacing) {
          ProgressView()
            .controlSize(.small)
          Text(String(localized: "Reading travel document…"))
            .foregroundStyle(.secondary)
        }
      } else {
        TextField(
          String(localized: "Card Access Number (CAN)"),
          text: $model.cardAccessNumber
        )
        .keyboardType(.numberPad)
        .autocorrectionDisabled()
        .accessibilityIdentifier("travelDocumentCanField")
        .onValueChange(of: model.cardAccessNumber) { typed in
          model.cardAccessNumber = LimitedDigits.cardAccessNumber(typed)
        }

        Button(String(localized: "Read")) {
          canRefused = false
          model.read()
        }
        .buttonStyle(.borderedProminent)
        .disabled(!model.canRead)
        .accessibilityIdentifier("readTravelDocumentButton")
      }
    }
  #endif
}
