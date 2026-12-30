// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  import CardCore
  import Foundation

  /// The card I/O of a first prime: the card's kind, PACE and the reads,
  /// inside the one field's exclusive card session.
  extension CardPriming {
    /// Stores a personal card's identity with the access number its PACE
    /// proved.
    internal typealias StorePersonalIdentity = (Identity, PersonalCardAccessNumber) throws -> Void

    /// Reads the authentication identity and any available counters.
    ///
    /// Runs on the card queue inside the field's exclusive session. The
    /// entry's selected kind controls which credential opens PACE; a card
    /// refusal cannot reinterpret a CAN as PIN 1 or a PIN 1 as CAN.
    /// The app stores the personal identity before probing the remaining
    /// counters. It approves publication to the token extension after
    /// the secured read returns.
    internal static func read(
      _ execution: HoldExecution,
      store: @escaping StorePersonalIdentity
    ) throws -> HoldRead {
      let waitBudget = Self.responseWait(
        for: execution.entry.kind,
        isRecovery: execution.isRecovery
      )
      switch execution.entry.kind {
      case .personal:
        guard let entered = execution.entry.personalAccessNumber() else {
          throw Failure.wrongCardAccessNumber
        }
        let opened = try execution.session.openCardSession(waits: waitBudget)
        do {
          let result = try execution.sheet.tracking {
            try Self.readPersonal(
              opened: opened, entered: entered, execution: execution, store: store)
          }
          if result.travel == nil { opened.end() }
          return result
        } catch {
          opened.end()
          throw error
        }

      case .organization:
        guard let pin1 = execution.entry.organizationPin1() else {
          throw Failure.pin1Unavailable
        }
        return try execution.session.withCardSession(waits: waitBudget, sheet: execution.sheet) {
          channel in
          try Self.readOrganization(channel: channel, pin1: pin1, execution: execution)
        }
      }
    }

    /// PACE with the entered access number, then the secured reads.
    ///
    /// A transport answer that stops inside the secured reads is
    /// interrupted communication: the card was found and the channel
    /// was open, so it is named as itself rather than folded into
    /// the generic unread-card sentence.
    private static func readPersonal(
      opened: SmartCardChannel.OpenSession,
      entered: CardAccessNumber,
      execution: HoldExecution,
      store: @escaping StorePersonalIdentity
    ) throws -> HoldRead {
      let underlying = opened.channel
      #if DEBUG
        let timing = DebugLaunchModes.selected() == .prime ? DebugNfcReadCheck(underlying) : nil
        let channel: any CardChannel = timing ?? underlying
      #else
        let channel = underlying
      #endif
      let prefersEstonian2018 =
        AnswerToReset(bytes: execution.session.answerToReset)?.indicatesEstonian2018 == true
      let session = try Self.establishPace(
        channel: channel,
        accessNumber: entered,
        prefersEstonian2018: prefersEstonian2018,
        sheet: execution.sheet,
        isRecovery: execution.isRecovery)
      OperationPhaseTrace.mark("priming-pace-done")
      #if DEBUG
        timing?.report(.pace)
      #endif
      let payload: Payload
      do {
        payload = try Self.readSecuredPayload(
          operations: session.operations,
          sheet: execution.sheet,
          store: { identity in
            guard let verified = session.verifiedNumber else { throw Failure.unidentifiedCard }
            try store(identity, verified)
          })
      } catch SmartCardChannel.TransportError.responseTimedOut,
        CardOperationError.exchangeUnanswered,
        CardOperationError.sessionUnavailable
      {
        throw Failure.communicationInterrupted
      }
      OperationPhaseTrace.mark("priming-secured-read-done")
      #if DEBUG
        timing?.report(.read)
      #endif
      return HoldRead(
        instance: payload.identity.instance,
        credentialReport: payload.credentialReport,
        travel: TravelRead(
          opened: opened, operations: session.operations, identity: payload.identity,
          request: execution.travel))
    }

    /// Runs PACE against the card, managing recovery feedback and error translation.
    private static func establishPace(
      channel: any CardChannel,
      accessNumber: CardAccessNumber,
      prefersEstonian2018: Bool,
      sheet: NearFieldSheet,
      isRecovery: Bool
    ) throws -> PersonalCardAccessNumber.Session {
      if isRecovery {
        sheet.startRecovery()
      }
      defer {
        sheet.stopRecovery()
      }
      OperationPhaseTrace.mark("priming-pace-begin")
      do {
        return try PersonalCardAccessNumber.Session(
          over: channel,
          accessNumber: accessNumber,
          prefersEstonian2018: prefersEstonian2018
        )
      } catch SmartCardChannel.TransportError.responseTimedOut {
        OperationPhaseTrace.mark("priming-pace-timed-out")
        throw Failure.secureChannelTimedOut
      } catch PaceEstablishment.Failure.authenticationTokenMismatch,
        PaceEstablishment.Failure.cardRejected(.authenticationFailed)
      {
        // PACE is the access number's proof: the session keys derive
        // from it, so a card that will not agree is a card these
        // digits do not describe. A card may answer with 6300.
        throw Failure.wrongCardAccessNumber
      }
    }

    /// Runs one blocking card exchange off the cooperative pool.
    internal static func onCardQueue<Value: Sendable>(
      _ body: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
      try await withCheckedThrowingContinuation { continuation in
        Self.cardQueue.async {
          continuation.resume(with: Result { try body() })
        }
      }
    }
  }

#endif
