// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
  import CardCore
  import Foundation

  extension WebEidCoordinator {
    internal static func browserCard() async -> CardRequest {
      let selection = CardSelection.shared
      if selection.retries == nil, !DemoMode.shared.isActive { await selection.reload() }
      return CardRequest()
    }

    internal static func inspect(
      _ command: WebEidCommand, card: CardRequest
    ) async -> Result<WebEidCardPreview, WebEidCardFailure> {
      guard !DemoMode.shared.isActive, card.retries != nil else { return .failure(.noCard) }
      return await CardRequest.$current.withValue(card) {
        await WebEidCardRunner.inspectCard(for: command)
      }
    }

    internal static func updateHealth(
      after result: Result<WebEidResponsePayload, WebEidCardFailure>,
      usedCredential: Bool
    ) {
      if case .failure(.pin2RequiresChangeBeforeSigning) = result {
        CardRequest.reportInitialPin2()
      } else if usedCredential {
        CardRequest.invalidateReading()
      }
    }

    #if REFINEID_REMOTE_CARD
      private static func phoneLoginResponse(
        _ response: Result<WebEidResponsePayload, WebEidCardFailure>, refusal: WebEidError
      ) -> Result<WebEidResponsePayload, WebEidError> {
        switch response {
        case .success(let payload):
          return .success(payload)
        case .failure(.userCancelled):
          return .failure(Self.cancelledError)
        case .failure(.protocolViolation):
          RappCardPromptNotificationRelay.shared.suggestUpdate()
          return .failure(refusal)
        case .failure:
          return .failure(refusal)
        }
      }

      /// Confirm the website here and leave PIN entry on the paired phone.
      internal func runPhoneLogin(
        _ request: WebEidBridgeRequest, login: RemoteWebEidLogin
      ) async -> Result<WebEidResponsePayload, WebEidError> {
        let refusal = WebEidError(code: .nativeFatal, message: "Card operation failed")
        guard !activeCancelled, !Task.isCancelled else { return .failure(Self.cancelledError) }
        guard Date() < request.expiresAt else { return .failure(Self.timeoutError) }
        guard login == RemoteWebEidLogin.current(for: request.command),
          let reader = DocumentRegistry.shared.phone
        else { return .failure(refusal) }
        let prompt = WebEidNativeAlert.ConfirmPrompt(
          title: Self.dialogTitle(for: request.command),
          origin: Self.originText(for: request.command),
          detail: String(localized: "Enter Basic PIN 1 on your paired phone."),
          confirmTitle: Self.confirmTitle(for: request.command),
          expiresAt: request.expiresAt)
        let answer = WebEidNativeAlert.requestConfirmation(prompt) { [weak self] in
          self?.activeCancelled ?? true
        }
        guard answer != .timedOut, Date() < request.expiresAt else {
          return .failure(Self.timeoutError)
        }
        guard answer == .confirmed, !activeCancelled else { return .failure(Self.cancelledError) }
        let response = await reader.requestAuthentication(login, request: request) {
          !Task.isCancelled
        }
        guard !activeCancelled, !Task.isCancelled else { return .failure(Self.cancelledError) }
        guard Date() < request.expiresAt else { return .failure(Self.timeoutError) }
        return Self.phoneLoginResponse(response, refusal: refusal)
      }
    #endif

    internal func requestInsertion(for request: WebEidBridgeRequest)
      -> WebEidNativeAlert.ConfirmOutcome
    {
      let prompt = WebEidNativeAlert.ConfirmPrompt(
        title: Self.dialogTitle(for: request.command),
        origin: Self.originText(for: request.command),
        detail: String(localized: "Insert your ID card into the reader."),
        confirmTitle: String(localized: "Try Again"),
        expiresAt: request.expiresAt
      )
      return WebEidNativeAlert.requestConfirmation(prompt) { [weak self] in
        self?.activeCancelled ?? true
      }
    }
  }
#endif
