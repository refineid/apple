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
    static let tabBarHorizontalPadding: CGFloat = 20
    static let tabBarTopPadding: CGFloat = 14
  }

  #if os(iOS) && REFINEID_LOCAL_CARD
    @ObservedObject private var demo = DemoMode.shared
  #endif

  @ObservedObject private var model = TravelDocumentModel.shared
  @ObservedObject private var cardPresence = CardPresence.shared
  #if os(macOS)
    #if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
      @StateObject private var server = MacTravelServer()
    #endif
    private let selection = CardSelection.shared
    private let identityModel = LoginIdentityModel.shared
  #endif
  @Environment(\.scenePhase)
  private var scenePhase

  #if os(macOS)
    private var preferredSlotName: String? { selection.selectedCard?.slotName }
  #endif

  internal var body: some View {
    formContainer
      .task { await syncSlotsAndAutoRead() }
      .onChange(of: cardPresence.isReaderCardPresent) { wasPresent, isPresent in
        if wasPresent, !isPresent {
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
          scheduleAutoRead(refresh: false)
        }
      #else
        .onChange(of: DocumentRegistry.shared.bindings) { _, _ in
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
        if phase != .active {
          model.clearAll()
        } else {
          scheduleAutoRead()
        }
      }
  }

  private var formContainer: some View {
    VStack(spacing: 0) {
      #if os(macOS)
        if model.slots.count > 1 {
          cardTabBar
        }
        Form {
          #if REFINEID_LOCAL_CARD && REFINEID_REMOTE_CARD
            if let passport = MacTravelServer.Passport.current {
              MacTravelOffer(passport: passport, server: server).id(passport.document)
            }
            // A paired read can supply the CAN while this window is open.
            // Starting a competing local read here would withdraw the offer.
            if server.device == nil || model.document != nil {
              documentContent
            }
          #else
            documentContent
          #endif
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
      #elseif REFINEID_LOCAL_CARD
        if demo.isActive {
          if scenePhase == .active {
            TravelIdentityView.VirtualTravel(card: demo.state.card).id(demo.sourceID)
          }
        } else {
          documentContent
        }
      #else
        documentContent
      #endif
    }
    #if os(macOS)
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: Layout.macWidth)
    #else
      .navigationBarTitleDisplayMode(.inline)
    #endif
  }

  @ViewBuilder private var documentContent: some View {
    if let document = model.document {
      TravelDocumentResultSection(document: document, model: model)
    } else {
      #if os(iOS)
        Form { accessContent }
      #else
        accessContent
      #endif
    }
  }

  @ViewBuilder private var accessContent: some View {
    if let selected = model.activeSlotName,
      TravelDocumentReader.attachedCardAutoReadPolicy(slotName: selected, registry: .shared)
        == .blockedNotTravelDocument
    {
      Text("This card has no travel document data.")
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

  #if os(macOS)
    private var cardTabBar: some View {
      Picker(
        String(localized: "Card"),
        selection: Binding(
          get: { model.activeSlotName ?? "" },
          set: { newSlot in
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
      if scenePhase == .active, !model.isReading, model.hasReaderAccess {
        TravelDocumentResultSection.ReaderRetry(model: model)
      } else {
        #if os(macOS)
          macCanEntry
        #else
          iosCanEntry
        #endif
      }
    }
  }

  #if os(macOS)
    @ViewBuilder private var macCanEntry: some View {
      if model.isReading {
        TravelDocumentMeter(percentage: model.percentage)
      } else if scenePhase == .active, let target = model.accessTarget {
        CodeBoxesField(
          label: String(localized: "Card Access Number (CAN)"),
          identifier: "travelDocumentCanField",
          caption: "CAN",
          length: CardAccessNumber.digitCount,
          groupSize: nil,
          concealed: true,
          text: accessText(for: target),
          refused: .constant(false),
          filter: LimitedDigits.cardAccessNumber,
          onComplete: { _ in model.read(for: target) },
          onSubmit: { model.read(for: target) }
        )
        .id(target)
      }
    }
  #else
    @ViewBuilder private var iosCanEntry: some View {
      if model.isReading {
        TravelDocumentMeter(percentage: model.percentage)
      } else if scenePhase == .active, let target = model.accessTarget {
        #if REFINEID_LOCAL_CARD
          if target.slot == nil {
            SetupAuthenticationView.travelEntry(identifier: "travelDocumentCanField") { number in
              guard scenePhase == .active, model.accessTarget == target else { return }
              model.read(access: number)
            }
            .id(target)
            .listRowInsets(EdgeInsets())
          } else {
            readerEntry(for: target)
          }
        #else
          readerEntry(for: target)
        #endif
      }
    }

    private func readerEntry(for target: TravelDocumentModel.AccessTarget) -> some View {
      CodeBoxesField(
        label: String(localized: "Card Access Number (CAN)"),
        identifier: "travelDocumentCanField",
        caption: "CAN",
        length: CardAccessNumber.digitCount,
        groupSize: nil,
        concealed: true,
        text: accessText(for: target),
        refused: .constant(false),
        filter: LimitedDigits.travelAccessNumber,
        onComplete: { _ in
          model.read(for: target)
        },
        keyboardType: .numberPad
      )
      .textContentType(.none)
      .id(target)
    }
  #endif

  private func accessText(for target: TravelDocumentModel.AccessTarget) -> Binding<String> {
    Binding(
      get: { model.accessTarget == target ? model.cardAccessNumber : "" },
      set: { value in
        guard scenePhase == .active, model.accessTarget == target else { return }
        model.cardAccessNumber = value
      })
  }

  private func scheduleAutoRead(refresh: Bool = true) {
    let session = model.lifetime
    Task {
      guard model.lifetime == session, scenePhase == .active else { return }
      if refresh {
        await syncSlotsAndAutoRead()
      } else {
        await model.readWithStoredCanIfAvailable()
      }
    }
  }

  private func syncSlotsAndAutoRead() async {
    guard !Task.isCancelled, scenePhase == .active, !DemoMode.shared.isActive else { return }
    #if os(macOS)
      model.refreshSlots(preferredSlotName: preferredSlotName)
    #else
      // Standalone iOS travel belongs to the antenna. Reader tabs have
      // their own presentation selected from the card menu.
      guard DocumentRegistry.shared.bindings.isEmpty else { return }
    #endif
    await model.readWithStoredCanIfAvailable()
  }
}
