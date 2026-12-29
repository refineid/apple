// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)

  import CardCore
  import Foundation

  /// Single-session iOS card execution for Web eID over NFC or an attached
  /// smart-card reader.
  extension WebEidCardRunner {
    /// Runs one Web eID command inside a single exclusive NFC or reader
    /// session.
    ///
    /// Personal cards (FINEID citizen, EstEID 2018, EstEID 2025) open with CAN
    /// PACE only, so certificate matching, EstEID 2025 initial PIN 2 checks,
    /// retry-floor probes, and the request deadline all run strictly before any
    /// PIN APDU is transmitted. Organization cards on NFC open PACE with the
    /// credential itself (`OrganizationCardStore.kind() == .organization`),
    /// where `PaceEstablishment` enforces the retry floor before spending a try.
    internal static func executeOnCard(
      command: WebEidCommand,
      pin: String?,
      transport: CardMaintenance.Transport,
      cardAccessNumber number: CardAccessNumber?,
      shouldContinue: @escaping @Sendable () -> Bool
    ) async -> Result<WebEidResponsePayload, WebEidCardFailure> {
      guard !Task.isCancelled, shouldContinue(), await CardRequest.acceptsResult else {
        return .failure(.cardError)
      }
      OrganizationCardStore.synchronize()
      let usesPinPace =
        OrganizationCardSupport.isEnabled && OrganizationCardStore.kind() == .organization
      let opener: CardMaintenance.CardOpener<Result<WebEidResponsePayload, WebEidCardFailure>>
      let operation: NearFieldOperation
      switch command {
      case .authenticate:
        guard let pin, Pin1(digits: pin) != nil else {
          return .failure(.invalidPinEntry)
        }
        opener =
          usesPinPace
          ? .pin(.pin1(pin), cardAccessNumber: number) { outcome, _ in
            .failure(Self.mapOutcomeFailure(outcome))
          }
          : .cardAccessNumber(number)
        operation = .authentication

      case .getSigningCertificate:
        opener = .cardAccessNumber(number)
        operation = .identity

      case .sign:
        guard let pin, Pin2(digits: pin) != nil else {
          return .failure(.invalidPinEntry)
        }
        opener =
          usesPinPace
          ? .pin(.pin2(pin), cardAccessNumber: number) { outcome, _ in
            .failure(Self.mapOutcomeFailure(outcome))
          }
          : .cardAccessNumber(number)
        operation = .signature

      case .status:
        return .failure(.cardError)
      }

      let answer = await CardMaintenance.onCard(
        transport: transport,
        opener: opener,
        operation: operation,
        completion: Self.feedback(for: operation, shouldContinue: shouldContinue)
      ) { operations in
        Self.runInSession(operations, command: command, pin: pin, shouldContinue: shouldContinue)
      }
      if case .failure(.pin2RequiresChangeBeforeSigning)? = answer {
        await CardRequest.reportInitialPin2()
      }
      guard await CardRequest.acceptsResult else { return .failure(.noCard) }
      return answer ?? .failure(.noCard)
    }

    private static func runInSession(
      _ operations: CardOperations,
      command: WebEidCommand,
      pin: String?,
      shouldContinue: @escaping @Sendable () -> Bool
    ) -> Result<WebEidResponsePayload, WebEidCardFailure> {
      guard shouldContinue() else {
        return .failure(.cardError)
      }
      let policy = SessionPolicy(
        expectedIdentity: nil,
        expectedChipSerial: nil,
        shouldContinue: shouldContinue
      )
      switch command {
      case .authenticate(let origin, let challengeNonce, _):
        return authenticateInSession(
          operations,
          origin: origin,
          challengeNonce: challengeNonce,
          pinDigits: pin ?? "",
          policy: policy
        )

      case .getSigningCertificate:
        return getSigningCertificateInSession(
          operations,
          expectedIdentity: nil
        )

      case .sign(let request):
        return signInSession(
          operations,
          request: request,
          pinDigits: pin ?? "",
          policy: policy
        )

      case .status:
        return .failure(.cardError)
      }
    }

    private static func feedback(
      for operation: NearFieldOperation, shouldContinue: @escaping @Sendable () -> Bool
    ) -> @Sendable (Result<WebEidResponsePayload, WebEidCardFailure>) -> NearFieldSheet.Completion {
      { result in
        guard shouldContinue() else { return .cancelled }
        return Self.completion(of: result, operation: operation)
      }
    }

    internal static func completion(
      of result: Result<WebEidResponsePayload, WebEidCardFailure>,
      operation: NearFieldOperation
    ) -> NearFieldSheet.Completion {
      switch result {
      case .success:
        return .succeeded

      case .failure(let failure):
        switch failure {
        case .userCancelled:
          return .cancelled

        case .certificateMismatch, .certificateUnavailable:
          return .failed(.certificate)

        case .pinRejected, .pinBlocked, .retryFloorRefused,
          .invalidPinEntry, .invalidated, .pin2RequiresChangeBeforeSigning:
          return .failed(.credential)

        case .unsupportedAlgorithm, .cardError, .protocolViolation, .noCard:
          return .failed(operation == .identity ? .certificate : .signature)
        }
      }
    }

    private static func mapOutcomeFailure(_ outcome: CardMaintenance.Outcome) -> WebEidCardFailure {
      switch outcome {
      case .rejected(let remaining):
        return .pinRejected(remaining: remaining)

      case .pinBlocked:
        return .pinBlocked

      case .floorRefused(let verdict):
        return .retryFloorRefused(verdict: verdict, remaining: nil)

      case .invalidated:
        return .invalidated

      case .invalidEntry:
        return .invalidPinEntry

      case .pin2ChangeRequired:
        return .pin2RequiresChangeBeforeSigning

      case .noCard:
        return .noCard

      case .success:
        assertionFailure("Unexpected .success outcome inside opener refusal callback")
        return .cardError

      case .failed, .alreadyActivated:
        return .cardError
      }
    }
  }

#endif
