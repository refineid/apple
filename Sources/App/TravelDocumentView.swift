// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

/// Interactive screen for reading ICAO Doc 9303 travel document (`eMRTD`) data
/// from FINEID identity cards and Finnish biometric passports via CAN.
///
/// Supports multiple attached cards on macOS through tabs titled by each card's
/// visible identification number, reuses any CAN already known for a card on
/// the NFC reader automatically, and clears all volatile credentials, MRZ text,
/// and biometric images when closed or moved to the background.
internal struct TravelDocumentView: View {
  private enum Layout {
    static let macWidth: CGFloat = 520
    static let spinnerSpacing: CGFloat = 8
    static let tabBarHorizontalPadding: CGFloat = 20
    static let tabBarTopPadding: CGFloat = 14
  }

  @ObservedObject private var model = TravelDocumentModel.shared
  @ObservedObject private var cardPresence = CardPresence.shared
  #if os(macOS)
    private let selection = CardSelection.shared
    private let identityModel = LoginIdentityModel.shared
  #endif
  @State private var canRefused = false
  @Environment(\.scenePhase)
  private var scenePhase

  #if os(macOS)
    private var preferredSlotName: String? {
      selection.selectedCard?.slotName
    }
  #endif

  internal var body: some View {
    formContainer
      .task { await syncSlotsAndAutoRead() }
      .onChange(of: cardPresence.isReaderCardPresent) { wasPresent, isPresent in
        if wasPresent, !isPresent {
          canRefused = false
          model.clearAll()
        }
      }
      #if os(macOS)
        .onChange(of: DocumentRegistry.shared.bindings) { _, _ in
          scheduleAutoRead()
        }
        .onChange(of: identityModel.generation) { _, _ in
          model.refreshSlots(preferredSlotName: preferredSlotName)
        }
        .onChange(of: model.selectedSlotName) { _, _ in
          canRefused = false
          scheduleAutoRead(refresh: false)
        }
      #else
        .onChange(of: DocumentRegistry.shared.bindings) { _, _ in
          canRefused = false
          model.clearAll()
          if scenePhase == .active { scheduleAutoRead() }
        }
      #endif
      .onChange(of: cardPresence.isReaderCardReady) { wasReady, isReady in
        guard !wasReady, isReady, model.document == nil, !model.hasAttemptedAutoRead else { return }
        scheduleAutoRead()
      }
      .onDisappear { model.clearAll() }
      .onChange(of: scenePhase) { _, phase in
        #if os(iOS)
          if phase != .active {
            model.clearAll()
          } else {
            scheduleAutoRead()
          }
        #else
          _ = phase
        #endif
      }
  }

  private var formContainer: some View {
    VStack(spacing: 0) {
      #if os(macOS)
        if model.slots.count > 1 {
          cardTabBar
        }
      #endif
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
      #endif
    }
    #if os(macOS)
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: Layout.macWidth)
    #else
      .navigationTitle(String(localized: "Travel Document"))
      .navigationBarTitleDisplayMode(.inline)
    #endif
  }

  #if os(macOS)
    private var cardTabBar: some View {
      Picker(
        String(localized: "Card"),
        selection: Binding(
          get: { model.activeSlotName ?? "" },
          set: { newSlot in
            canRefused = false
            model.selectedSlotName = newSlot
          }
        )
      ) {
        ForEach(model.slots, id: \.documentID) { slot in
          Text(verbatim: slot.title).tag(slot.slotName)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .padding(.horizontal, Layout.tabBarHorizontalPadding)
      .padding(.top, Layout.tabBarTopPadding)
      .accessibilityIdentifier("travelDocumentCardTabs")
    }
  #endif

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
          onComplete: { _ in model.read() },
          onSubmit: { model.read() }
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

  private func scheduleAutoRead(refresh: Bool = true) {
    let session = model.lifetime
    Task {
      guard model.lifetime == session else { return }
      if refresh {
        await syncSlotsAndAutoRead()
      } else {
        await model.readWithStoredCanIfAvailable()
      }
    }
  }

  private func syncSlotsAndAutoRead() async {
    guard !Task.isCancelled else { return }
    #if os(macOS)
      model.refreshSlots(preferredSlotName: preferredSlotName)
    #else
      guard scenePhase == .active else { return }
      model.refreshSlots(preferredSlotName: nil)
    #endif
    await model.readWithStoredCanIfAvailable()
  }
}
