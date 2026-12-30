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

    private static func citizenSetup(_ execution: HoldExecution) -> PrimeLookupIdentifier? {
      guard
        case .recognized(let model, _) = FineidCardModel.travelAccess(
          answerToReset: execution.session.answerToReset), model != .finnishPassport
      else { return nil }
      return execution.lookup
    }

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
        return try execution.session.withCardSession(waits: waitBudget, sheet: execution.sheet) {
          transport in
          try Self.readPersonal(
            underlying: transport, entered: entered, execution: execution, store: store)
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
      underlying: SmartCardChannel,
      entered: CardAccessNumber,
      execution: HoldExecution,
      store: @escaping StorePersonalIdentity
    ) throws -> HoldRead {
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
        execution: execution)
      OperationPhaseTrace.mark("priming-pace-done")
      #if DEBUG
        timing?.report(.pace)
      #endif
      let payload: Payload
      do {
        if let returning = try Self.returningCitizen(session, execution: execution) {
          #if DEBUG
            timing?.report(.read)
          #endif
          return returning
        }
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
        credentialReport: payload.credentialReport)
    }

    /// Reuse only an existing system token and its original selected generation.
    ///
    /// A new registration needs fresh activation evidence before publication.
    private static func returningCitizen(
      _ session: PersonalCardAccessNumber.Session, execution: HoldExecution
    ) throws -> HoldRead? {
      guard Self.citizenSetup(execution) != nil else { return nil }
      let returning = try session.beginCitizenSetup { candidate in
        guard !execution.isRecovery, candidate.signingCheck == .onDemand,
          let printed = PrintedSerial(chipSerial: candidate.chip)
        else { return false }
        return Self.isRegistered(TokenInstanceID(printedSerial: printed))
      }
      if let selected = returning, let printed = PrintedSerial(chipSerial: selected.chip) {
        let instance = TokenInstanceID(printedSerial: printed)
        guard Self.isRegistered(instance), selected.isCurrent else {
          throw Failure.unidentifiedCard
        }
        execution.sheet.reach(.stored)
        OperationPhaseTrace.mark("priming-secured-read-done")
        return HoldRead(instance: instance, credentialReport: nil, reused: selected)
      }
      try session.operations.collectSetupActivation()
      return nil
    }

    /// Runs PACE against the card, managing recovery feedback and error translation.
    private static func establishPace(
      channel: any CardChannel,
      accessNumber: CardAccessNumber,
      prefersEstonian2018: Bool,
      execution: HoldExecution
    ) throws -> PersonalCardAccessNumber.Session {
      if execution.isRecovery {
        execution.sheet.startRecovery()
      }
      defer {
        execution.sheet.stopRecovery()
      }
      OperationPhaseTrace.mark("priming-pace-begin")
      do {
        if let citizen = Self.citizenSetup(execution) {
          return try PersonalCardAccessNumber.Session(
            over: channel, accessNumber: accessNumber, antennaSetup: citizen)
        }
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
