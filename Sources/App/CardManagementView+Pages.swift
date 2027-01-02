// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import SwiftUI

extension CardManagementView {
  // MARK: Lifecycle

  /// Management with no activation outcome to report.
  internal init(
    readerCardIsPresent: Bool,
    activationRequired: Bool,
    cardAccessNumber: CardAccessNumber?
  ) {
    self.init(
      readerCardIsPresent: readerCardIsPresent,
      activationRequired: activationRequired,
      cardAccessNumber: cardAccessNumber,
      activation: nil,
      activationNeeds: nil,
      pinLengths: nil,
      onActivationSucceeded: nil
    )
  }

  // MARK: Static Functions

  internal static func initialTask(
    for recovery: CredentialRetryHealth.Recovery?,
    pin2RequiresChange: Bool
  ) -> ManagementTask {
    switch recovery {
    case .resetPin1, .resetBothPins:
      .resetPin1

    case .resetPin2:
      .resetPin2

    case .useOtherSoftware, nil:
      pin2RequiresChange ? .changePin2 : .changePin1
    }
  }

  // MARK: Content Views

  @ViewBuilder
  internal func recoveryGuidanceSection(
    retryHealth: CredentialRetryHealth,
    model: CardManagementModel
  ) -> some View {
    if model.failure == nil, model.notice == nil {
      let numbering = model.pinLengths?.numbering
      switch retryHealth.recovery {
      case .resetPin1:
        Section {
          CredentialOutcomeText(
            message: CredentialOutcomeMessage.recoveryGuidance(for: .pin1, numbering: numbering),
            tone: .notice)
        }

      case .resetPin2:
        Section {
          CredentialOutcomeText(
            message: CredentialOutcomeMessage.recoveryGuidance(for: .pin2, numbering: numbering),
            tone: .notice)
        }

      case .resetBothPins:
        Section {
          CredentialOutcomeText(
            message: CredentialOutcomeMessage.recoveryGuidance(for: .pin1, numbering: numbering)
              + "\n"
              + CredentialOutcomeMessage.recoveryGuidance(for: .pin2, numbering: numbering),
            tone: .notice)
        }

      case .useOtherSoftware:
        Section {
          CredentialOutcomeText(
            message: CredentialOutcomeMessage.otherSoftwareRecovery(),
            tone: .failure)
        }

      case nil:
        EmptyView()
      }
    }
  }

  @ViewBuilder
  internal func connectionSection(
    model: CardManagementModel,
    readerCardIsPresent: Bool,
    usesProvidedCardAccessNumber: Bool,
    isContactlessCardPresent: Bool
  ) -> some View {
    #if os(iOS)
      if !readerCardIsPresent,
        model.transport == .nearField,
        !model.usesOrganizationPACE,
        !usesProvidedCardAccessNumber
      {
        iosNearFieldConnectionSection(model: model)
      }
    #elseif os(macOS) && FEATURE_CONTACTLESS
      if isContactlessCardPresent, !usesProvidedCardAccessNumber {
        macOsContactlessConnectionSection(model: model)
      }
    #endif
  }

  #if os(iOS)
    @ViewBuilder
    private func iosNearFieldConnectionSection(model: CardManagementModel) -> some View {
      let number = Binding(
        get: { model.cardAccessNumber },
        set: { model.cardAccessNumber = LimitedDigits.cardAccessNumber($0) }
      )
      let read = Button("Read card") { Task { await model.refresh() } }
        .disabled(model.cardOperationInProgress || !model.canContactCard)
        .accessibilityIdentifier("managementReadCard")
      if awaitsActivation {
        CardCredentialRow(
          identifier: "managementCardAccessNumber", kind: .personal,
          canStart: model.canContactCard, entry: number
        )
        read.buttonStyle(.glass)
      } else {
        Section("NFC") {
          TextField("Card Access Number (CAN)", text: number)
            .textContentType(.oneTimeCode)
            .keyboardType(.numberPad)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .writingToolsBehavior(.disabled)
            .accessibilityIdentifier("managementCardAccessNumber")
          read
        }
      }
    }
  #endif

  #if os(macOS) && FEATURE_CONTACTLESS
    @ViewBuilder
    private func macOsContactlessConnectionSection(model: CardManagementModel) -> some View {
      Section("NFC") {
        TextField(
          "Card Access Number (CAN)",
          text: Binding(
            get: { model.cardAccessNumber },
            set: { model.cardAccessNumber = $0 }
          )
        )
        .autocorrectionDisabled()
        .writingToolsBehavior(.disabled)
        .onValueChange(of: model.cardAccessNumber) { typed in
          model.cardAccessNumber = LimitedDigits.cardAccessNumber(typed)
        }
        .accessibilityIdentifier("managementCardAccessNumber")
        Button("Read card") {
          Task { await model.refresh() }
        }
        .disabled(
          model.cardOperationInProgress
            || model.cardAccessNumber.count != CardAccessNumber.digitCount
        )
        .accessibilityIdentifier("managementReadCard")
      }
    }
  #endif

  /// The both-PINs reset when it is offered, then the task selector and
  /// the chosen task's form.
  @ViewBuilder
  internal func managementForms(
    model: CardManagementModel,
    lengths: CardPinLengths,
    offersBothPinsReset: Bool,
    tasks: [ManagementTask],
    selection: Binding<ManagementTask>
  ) -> some View {
    if offersBothPinsReset, model.notice == nil {
      CredentialResetBothSection(model: model, lengths: lengths)
    }
    if !tasks.isEmpty {
      taskSelector(tasks: tasks, selection: selection)
      if model.notice == nil, tasks.contains(selection.wrappedValue) {
        page(for: selection.wrappedValue, model: model, lengths: lengths)
      }
    }
  }

  /// The form one tab shows.
  @ViewBuilder
  internal func page(
    for task: ManagementTask,
    model: CardManagementModel,
    lengths: CardPinLengths
  ) -> some View {
    switch task {
    case .changePin1:
      CredentialChangeSection(model: model, credential: .pin1, lengths: lengths)
        .id(task)

    case .changePin2:
      CredentialChangeSection(model: model, credential: .pin2, lengths: lengths)
        .id(task)

    case .resetPin1:
      CredentialUnblockSection(model: model, target: .pin1, lengths: lengths)

    case .resetPin2:
      CredentialUnblockSection(model: model, target: .pin2, lengths: lengths)
    }
  }
}
