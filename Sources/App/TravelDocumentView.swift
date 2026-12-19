// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Interactive screen for reading ICAO Doc 9303 travel document (`eMRTD`) data
/// from FINEID identity cards and Finnish biometric passports via CAN or MRZ.
///
/// Clears all volatile credentials, MRZ text, and biometric images when closed
/// or moved to the background.
internal struct TravelDocumentView: View {
  private enum Layout {
    static let macMinWidth: CGFloat = 520
    static let macMinHeight: CGFloat = 420
    static let canGroupSize = 3
    static let buttonSpacing: CGFloat = 12
  }

  @StateObject private var model = TravelDocumentModel()
  @State private var canRefused = false
  @Environment(\.scenePhase)
  private var scenePhase

  internal var body: some View {
    Form {
      accessSection
      if let failure = model.failureMessage {
        Section {
          CredentialOutcomeText(message: failure, tone: .failure)
            .accessibilityIdentifier("travelDocumentFailure")
        }
      }
      if let document = model.document {
        TravelDocumentResultSection(
          document: document,
          modelName: model.documentModelName
        )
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
      Picker(String(localized: "Access Key"), selection: $model.accessMode) {
        ForEach(TravelDocumentAccessMode.allCases, id: \.self) { mode in
          Text(mode.label).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .disabled(model.isReading)
      .accessibilityIdentifier("travelDocumentAccessMode")

      switch model.accessMode {
      case .can:
        canInputField

      case .mrz:
        mrzInputFields
      }

      actionRow
    } header: {
      CompactSectionHeader(title: String(localized: "Read Travel Document"))
    } footer: {
      Text(accessFooterText)
    }
  }

  @ViewBuilder private var canInputField: some View {
    #if os(macOS)
      CodeBoxesField(
        label: String(localized: "Card Access Number (CAN)"),
        identifier: "travelDocumentCanField",
        caption: String(localized: "CAN"),
        length: CardAccessNumber.digitCount,
        groupSize: Layout.canGroupSize,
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
      .disabled(model.isReading)
    #else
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
    #endif
  }

  @ViewBuilder private var mrzInputFields: some View {
    TextField(
      String(localized: "Document Number"),
      text: $model.documentNumber
    )
    .autocorrectionDisabled()
    .disabled(model.isReading)
    .accessibilityIdentifier("travelDocumentNumberField")
    .onValueChange(of: model.documentNumber) { typed in
      model.documentNumber = TravelDocumentModel.filterDocumentNumber(typed)
    }

    TextField(
      String(localized: "Date of Birth (YYMMDD)"),
      text: $model.dateOfBirth
    )
    #if os(iOS)
      .keyboardType(.numberPad)
    #endif
    .autocorrectionDisabled()
    .disabled(model.isReading)
    .accessibilityIdentifier("travelDocumentBirthField")
    .onValueChange(of: model.dateOfBirth) { typed in
      model.dateOfBirth = TravelDocumentModel.filterDateDigits(typed)
    }

    TextField(
      String(localized: "Date of Expiry (YYMMDD)"),
      text: $model.dateOfExpiry
    )
    #if os(iOS)
      .keyboardType(.numberPad)
    #endif
    .autocorrectionDisabled()
    .disabled(model.isReading)
    .accessibilityIdentifier("travelDocumentExpiryField")
    .onValueChange(of: model.dateOfExpiry) { typed in
      model.dateOfExpiry = TravelDocumentModel.filterDateDigits(typed)
    }
  }

  private var actionRow: some View {
    HStack(spacing: Layout.buttonSpacing) {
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

      if model.document != nil || model.failureMessage != nil {
        Button(String(localized: "Clear")) {
          canRefused = false
          model.clearResult()
        }
        .accessibilityIdentifier("clearTravelDocumentButton")
      }
    }
  }

  private var accessFooterText: String {
    switch model.accessMode {
    case .can:
      String(
        localized:
          "Enter the 6-digit CAN printed on your FINEID card or Finnish passport (2023 or newer)."
      )

    case .mrz:
      String(
        localized:
          "Enter document number, date of birth, and date of expiry (YYMMDD) from the passport MRZ."
      )
    }
  }
}
