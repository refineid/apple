// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  import CardCore
  import CryptoTokenKit
  import Foundation

  /// The setup flow that teaches this iPhone the card, so later signing
  /// fields spend their time only on PACE, PIN1, and the signature.
  ///
  /// Priming uses ONE system NFC field: the app opens the CryptoTokenKit
  /// slot, and inside that single hold runs PACE, reads the public
  /// authentication metadata, stores it, and registers the resulting
  /// token. `ctkd` asks the token extension for a token the moment the
  /// card enters the slot -- while PACE is still running -- so the
  /// extension bridges the gap with a bounded wait for the prime this
  /// flow is about to write (`TokenDriver.awaitPrime`).
  ///
  /// Three rules shape this flow, each bought with a measured on-device
  /// failure:
  ///
  /// 1. On the system-driven path `ctkd` owns the slot and ends it about
  ///    two seconds after the mint. The token extension therefore takes
  ///    its card session during `createToken` and KEEPS it for the
  ///    signature; a fresh `beginSession` in the sign fails with TKError
  ///    -7. During THIS flow a registration mark, written before the
  ///    slot opens, tells the extension to publish metadata without
  ///    taking a session, so the app keeps the card to itself.
  /// 2. That held session is released only when the slot state is
  ///    genuinely `.missing` (``NearFieldCardSession/isMissing``).
  ///    Releasing on any other non-`validCard` state tore a signature
  ///    down part way through a read.
  /// 3. Setup reads the public authentication metadata once. Personal
  ///    setup never opens the travel application or reads either image.
  ///
  /// `registerSmartCard` is called while the card is LIVE in the slot.
  /// Registering after the card has left finds nothing to register.
  ///
  /// Provenance: `SafariIdentityPrime.primeAndRegisterWithOneSystemNFC`
  /// and `registerVisibleTokens` in the donor
  /// `platform/apple/RefineID/Local/SafariIdentityPrime+OneSystemNFC.swift`
  /// and `SafariIdentityPrime+LiveRegistration.swift`.
  extension CardPriming {
    /// Only the eID path can produce a stored or registered identity.
    internal enum SetupResult: Sendable {
      case identity(Outcome)
      case passport(TravelDocumentReader.ReadResult)
      case passportFailed(TravelDocumentReader.ReadError)
    }

    /// What one priming run achieved.
    internal struct Outcome: Sendable {
      /// Whether the primed identity reached the prime store.
      internal let stored: Bool

      /// Whether the live card was registered for system logins.
      internal let registered: Bool

      /// One sentence for the holder, whatever happened.
      internal let summary: String

      /// Whether the holder closed the sheet themselves.
      ///
      /// Distinct from failure on purpose: someone who cancels knows
      /// what they did and should not be told off for it with an error
      /// tone.
      internal var cancelled: Bool = false

      /// A new field can recover this transport failure without changing CAN.
      internal var retryable: Bool = false

      /// What the card said, when it said something the caller can route on.
      internal var refusal: CardSetupRefusal?

      /// The credential counters this hold read, for the health display and
      /// the recovery route.
      internal var credentialReport: CredentialProbeReport?
    }

    /// Context needed to read, store, and register a live card hold.
    internal struct HoldExecution: Sendable {
      internal let session: NearFieldCardSession
      internal let sheet: NearFieldSheet
      internal let lookup: PrimeLookupIdentifier

      /// The credential bound to the selected card kind.
      internal let entry: SetupEntry

      internal let isRecovery: Bool
    }

    /// What the reads of one hold leave for its registration.
    internal struct HoldRead: Sendable {
      /// The token instance the identity was stored under.
      internal let instance: TokenInstanceID

      /// The credential counters the hold read, when it read them.
      internal let credentialReport: CredentialProbeReport?
    }

    /// Shown under Apple's own "Ready to Scan" title whenever the system
    /// later asks for this card.
    ///
    /// The title already says an action is wanted, so this only names the
    /// card.
    internal static let registrationPrompt = String(
      localized: "Hold your identity card against the top back of the iPhone and keep it still.")

    /// How many times registration is attempted while the card is live.
    ///
    /// The attempts are immediate and back to back: they separate a
    /// transient miss, where one succeeds, from a deterministic
    /// precondition failure, where they all fail the same way. Waiting
    /// between them would only spend the hold.
    internal static let registrationAttemptLimit: Int = 3

    /// How many times the token watcher is asked whether `ctkd` has
    /// published the token for this card yet.
    internal static let tokenPollLimit: Int = 40

    /// Wait between two looks at the token watcher.
    internal static let tokenPollInterval: Duration = .milliseconds(100)

    /// The queue every blocking card exchange runs on.
    ///
    /// `SmartCardChannel` drives each APDU with a semaphore, so the wait
    /// must never land on the cooperative pool or the main thread.
    internal static let cardQueue = DispatchQueue(label: "fi.refineid.priming.card")

    /// Primes the card on the antenna from what the setup entry holds,
    /// optionally using extended recovery mode for throttled cards.
    ///
    /// The entry is already bound to the selected card kind: a personal
    /// card's access number or an organization card's PIN 1.
    internal static func prime(
      entry: SetupEntry,
      isRecovery: Bool,
      travelLifetime: UUID
    ) async -> SetupResult {
      guard entry.kind != .organization || OrganizationCardSupport.isEnabled else {
        #if DEBUG
          DevErrorLog.report(
            "setup refused: organization card not supported in this build", source: .app)
        #endif
        return .identity(Self.failure(Failure.organizationUnsupported))
      }
      // A retry can outlive the prompt and a trip to Settings.
      guard entry.matches(OrganizationCardStore.kind()) else {
        return .identity(Self.failure(NearFieldCardSession.Failure.dismissed))
      }
      // Publish the kind first. NearFieldCardSession marks the field
      // exactly once before it asks the system for the slot.
      ContactlessCardKindStore.save(entry.kind)
      OperationPhaseTrace.begin()
      let session: NearFieldCardSession
      do {
        session = try await NearFieldCardSession.open(showing: .setup)
      } catch {
        OperationPhaseTrace.mark("priming-session-failed")
        #if DEBUG
          DevErrorLog.report("setup: no card session", source: .app)
        #endif
        return .identity(Self.failure(error))
      }
      OperationPhaseTrace.mark("priming-session-acquired")
      defer { session.end() }
      // Only a confirmed identity card enters the five-step setup meter.
      switch entry.target(answerToReset: session.answerToReset) {
      case .passport:
        guard let access = entry.personalAccessNumber() else {
          return .identity(Self.failure(Failure.unidentifiedCard))
        }
        return await readPassport(
          access: access, in: session, lifetime: travelLifetime)
      case .incompatible:
        session.update(message: String(localized: "Not a supported identity card"))
        return .identity(Self.failure(Failure.unidentifiedCard))
      case .identity:
        break
      }

      let outcome = await Self.hold(
        session: session,
        sheet: session.meter(.setup),
        entry: entry,
        isRecovery: isRecovery)
      await CardPrimingFeedback.report(succeeded: outcome.stored && outcome.registered)
      return .identity(outcome)
    }

    private static func readPassport(
      access: CardAccessNumber,
      in session: NearFieldCardSession,
      lifetime: UUID
    ) async -> SetupResult {
      do {
        let read = try await TravelDocumentReader.passportDetails(
          access: access, in: session, lifetime: lifetime)
        guard !Task.isCancelled, !session.isMissing else {
          return .identity(Self.failure(NearFieldCardSession.Failure.dismissed))
        }
        await CardPrimingFeedback.report(succeeded: true)
        return .passport(read)
      } catch {
        guard !Task.isCancelled, !session.isMissing,
          let failure = error as? TravelDocumentReader.ReadError
        else {
          return .identity(Self.failure(NearFieldCardSession.Failure.dismissed))
        }
        session.update(message: failure.localizedDescription)
        await CardPrimingFeedback.report(succeeded: false)
        return .passportFailed(failure)
      }
    }

    /// Everything done with the card live and the panel up.
    private static func hold(
      session: NearFieldCardSession,
      sheet: NearFieldSheet,
      entry: SetupEntry,
      isRecovery: Bool
    ) async -> Outcome {
      guard
        let lookup = PrimeLookupIdentifier(answerToReset: session.answerToReset)
      else {
        sheet.fail(at: .secureChannel, saying: Self.sheetMessage(for: Failure.unidentifiedCard))
        return Self.failure(Failure.unidentifiedCard)
      }

      let execution = HoldExecution(
        session: session,
        sheet: sheet,
        lookup: lookup,
        entry: entry,
        isRecovery: isRecovery)
      return await Self.readStoreRegister(execution: execution)
    }

    /// An Outcome that achieved nothing, explained.
    private static func failure(_ error: any Error) -> Outcome {
      Outcome(
        stored: false,
        registered: false,
        summary: Self.summary(for: error),
        cancelled: (error as? NearFieldCardSession.Failure) == .dismissed,
        retryable: Self.canRetryRead(after: error),
        refusal: Self.refusal(for: error))
    }

    /// The routable part of a failure, when the card named one.
    private static func refusal(for error: any Error) -> CardSetupRefusal? {
      switch error as? Failure {
      case .wrongCardAccessNumber:
        .wrongCardAccessNumber

      case .secureChannelTimedOut:
        .secureChannelTimedOut

      case .activationRequired(let activation, let needs, let pinLengths):
        .activationRequired(activation: activation, needs: needs, pinLengths: pinLengths)

      default:
        nil
      }
    }

    /// Reads the card in this same field, stores the prime, registers.
    private static func readStoreRegister(execution: HoldExecution) async -> Outcome {
      let field = execution.session.fieldID
      guard PrimeStore.registrationID == field else {
        execution.sheet.fail(at: nil, saying: Self.sheetMessage(for: Failure.primeNotStored))
        return Self.failure(Failure.primeNotStored)
      }
      let read: HoldRead
      do {
        read = try await Self.onCardQueue {
          try Self.read(
            execution,
            store: { identity, accessNumber in
              try Self.store(identity, accessNumber: accessNumber, execution: execution)
            })
        }
      } catch let recovery as RecoveryRequired {
        let reason = Failure.pin1Unavailable
        execution.sheet.fail(at: nil, saying: Self.sheetMessage(for: reason))
        var outcome = Self.failure(reason)
        outcome.credentialReport = recovery.report
        return outcome
      } catch {
        OperationPhaseTrace.mark("priming-read-failed")
        #if DEBUG
          DevErrorLog.report(
            "setup: hold failed",
            source: .app)
        #endif
        // The sheet is the only thing a holder can see while holding, so
        // it carries the detail rather than a shrug. Nothing here names
        // a PIN, CAN or the holder.
        execution.sheet.fail(at: nil, saying: Self.sheetMessage(for: error))
        return Self.failure(error)
      }

      return await Self.finish(read, execution: execution)
    }

    /// Writes the access number and the prime while the card is still in
    /// the field.
    ///
    /// The exact record is what the extension's mint -- already waiting
    /// in this field -- publishes from, and what every later signing
    /// field reads. The registration mark written before the slot opened
    /// keeps that waiting mint from taking the card session away from
    /// this flow. A fresh registration retains no previous signing leaf.
    private static func store(
      _ identity: Identity,
      accessNumber: PersonalCardAccessNumber,
      execution: HoldExecution
    ) throws {
      guard
        let primed = CardCredentialStore.primedIdentity(
          verified: accessNumber,
          certificate: identity.certificate,
          issuer: identity.issuer,
          chipSerial: identity.chipSerial,
          activationCheck: identity.activationCheck,
          signingCheck: identity.signingCheck,
          printedSerial: identity.printedSerial,
          cardNumbering: identity.cardNumbering)
      else {
        throw Failure.primeNotStored
      }
      try CardStateReset.registrationLock.withLockUnchecked { owner in
        guard owner == execution.session.fieldID, try PrimeStore.checkedRegistrationID() == owner
        else {
          throw Failure.primeNotStored
        }
        let stored = CardCredentialStore.save(
          cardAccessNumber: accessNumber, identity: primed, forLookup: execution.lookup)
        guard stored == errSecSuccess else { throw Self.storeFailure(stored) }
        guard AntennaTravelCache.discardPreview() else { throw Failure.primeNotStored }
      }
    }

    /// Why a keychain write that answered `status` left nothing stored.
    internal static func storeFailure(_ status: OSStatus) -> any Error {
      StorageFailure.isOutOfSpace(status) ? StorageFailure.outOfSpace : Failure.primeNotStored
    }

    /// Registers the live card and reports how the hold ended.
    ///
    /// Split from `prime` only so each stays readable; it must still run
    /// with the card in the slot, which is why it takes the live session
    /// rather than being called after the hold.
    private static func finish(
      _ read: HoldRead,
      execution: HoldExecution
    ) async -> Outcome {
      OperationPhaseTrace.mark("priming-stored")
      execution.sheet.reach(.registered)
      let field = execution.session.fieldID
      let approved = CardStateReset.registrationLock.withLock { owner in
        owner == field && !Task.isCancelled && PrimeStore.approveRegistration(field)
      }
      var registered = false
      if approved {
        registered = await Self.register(instance: read.instance, session: execution.session)
      }
      guard approved, CardStateReset.registrationLock.withLock({ $0 == field }),
        PrimeStore.registrationApproved(field)
      else {
        execution.sheet.fail(at: nil, saying: Self.sheetMessage(for: Failure.primeNotStored))
        return Self.failure(Failure.primeNotStored)
      }
      OperationPhaseTrace.mark(registered ? "priming-registered" : "priming-register-failed")
      if registered {
        execution.sheet.finish()
      } else {
        #if DEBUG
          DevErrorLog.report("setup: the card was not registered for the system", source: .app)
        #endif
        execution.sheet.fail(
          at: .registered, saying: String(localized: "Safari setup did not finish."))
      }
      return Outcome(
        stored: true,
        registered: registered,
        summary: registered
          ? String(localized: "The system is ready.")
          : String(
            localized: """
              The card details were stored, but Safari setup did not \
              finish. Try priming the card again.
              """),
        credentialReport: read.credentialReport)
    }
  }

#endif
