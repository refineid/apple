// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation
  import RappEngine

  /// Exhaustive semantic dispatcher for one authenticated phone-side RAPP
  /// session. It sees no wire frames and owns no transport capability.
  ///
  /// Its prompts and summons name the computer of the session's own
  /// pairing, and ending the session takes down its own prompt and no
  /// other session's.
  internal actor RappPhoneProxyDispatcher {
    // MARK: Properties

    internal let inbox: RappAuthorizationInbox
    /// The pairing the session runs over.
    internal let pairID: Data
    /// The name the session's computer gave when it paired, for the prompt
    /// and the summons.
    internal let requesterName: String
    /// The session this dispatcher serves.
    internal let session: UUID
    /// Process-local ordinal (`1`, `2`, ...) written to ``HolderTrace``.
    internal let traceOrdinal: Int
    /// Holds credential actions while the phone is locked.
    internal let unlockGate: CustodianUnlockGate<ServedSession.Turn>
    /// PIN 1 for each browser authentication, typed or held, until the card
    /// command spends it.
    internal var pin1ByOperation: [RappOperationIdentifier: RappCardExecutor.SigningPin] = [:]
    /// A hold used to sign must still be live when its result leaves the phone.
    internal var signedWithHold: [RappOperationIdentifier: HeldPin1.Lease] = [:]
    /// Survives handoff to the card executor so a close during NFC can revoke the entry.
    internal var credentialCancellations: [RappOperationIdentifier: WebEidCancellation] = [:]
    /// The personal card selected before the Web eID prompt.
    internal var registrations: [RappOperationIdentifier: RegisteredWebLogin] = [:]
    /// Qualified leaf returned by this session, never shared across pairings.
    internal var selectedSigningOffer: PhonePersistentTokenRelay.SigningOffer?
    internal var signingRead: RappOperationIdentifier?
    internal var readCancellation: WebEidCancellation?
    /// Only this authenticated session can answer a matching SCS execute.
    internal var scs = ScsSession()
    /// PIN 2 the holder typed for each signature or batch, until the card
    /// command spends it; never kept beyond it (RAPP v26.12.29 §11 item 2).
    internal var pin2ByOperation: [RappOperationIdentifier: Pin2Entry] = [:]
    /// The prompt each operation shows the holder, by operation.
    internal var requestIDs: [RappOperationIdentifier: String] = [:]
    /// The operations whose PIN prompt reached the screen, so the requester
    /// hears `consent_shown` once for each (§8.2 item 3).
    internal var promptedOperations: Set<RappOperationIdentifier> = []
    /// Whether the session closed, so nothing of it waits for an unlock.
    internal var sessionEnded = false
    internal var travelAccess:
      [RappOperationIdentifier: (
        approval: PhoneTravelPermission.Attempt,
        decision: TravelDisclosure.Decision
      )] = [:]

    // MARK: Lifecycle

    internal init(
      inbox: RappAuthorizationInbox,
      pairID: Data,
      requesterName: String,
      session: UUID,
      traceOrdinal: Int,
      unlockGate: CustodianUnlockGate<ServedSession.Turn>
    ) {
      self.inbox = inbox
      self.pairID = pairID
      self.requesterName = requesterName
      self.session = session
      self.traceOrdinal = traceOrdinal
      self.unlockGate = unlockGate
    }

    // MARK: Functions

    private func acceptsRoute(
      _ event: RappConnectionCoordinator.Event,
      from coordinator: RappConnectionCoordinator
    ) async -> Bool {
      switch event {
      case .inspectPrerequisites(let operationID, _), .awaitUserApproval(let operationID, _),
        .executeSafeRead(let operationID, _), .executeCardCommand(let operationID, _):
        guard await RappCardRoute.current.isCurrent else {
          try? await coordinator.cardError(operationID: operationID)
          return false
        }
      default:
        break
      }
      return true
    }

    internal func receive(
      _ event: RappConnectionCoordinator.Event,
      from coordinator: RappConnectionCoordinator,
      scsOffer: PhonePersistentTokenRelay.SigningLifetime?
    ) async {
      guard await acceptsRoute(event, from: coordinator) else { return }
      switch event {
      case .established, .progress, .travelProgress, .cardStatus, .peerNamed:
        return

      case .inspectPrerequisites(let operationID, let operation):
        if operation.kind == .scsSign {
          await inspectScs(
            operationID, operation: operation, offer: scsOffer, coordinator: coordinator)
          return
        }
        await inspectPrerequisites(
          operationID: operationID, operation: operation, coordinator: coordinator)

      case .awaitUserApproval(let operationID, let operation):
        await handleApproval(
          operationID: operationID, operation: operation, coordinator: coordinator)

      case .executeSafeRead(let operationID, let operation):
        await executeSafeRead(
          operationID: operationID, operation: operation, coordinator: coordinator)

      case .executeCardCommand(let operationID, let operation):
        await executeCardCommand(
          operationID: operationID, operation: operation, coordinator: coordinator)

      case .completed(let operationID, _), .terminal(let operationID, _),
        .operationEnded(.dropped(let operationID)),
        .operationEnded(.cardExchangeContinues(let operationID)), .answered(let operationID):
        if signingRead == operationID {
          readCancellation?.trip()
          signingRead = nil
          await HolderSummons.shared.cancel(owner: session)
        }
        await cancel(operationID)

      case .closed:
        await cleanup()
      }
    }

    /// The prompt identifier for `operationID`, made once per operation.
    internal func requestID(for operationID: RappOperationIdentifier) -> String {
      if let existing = requestIDs[operationID] { return existing }
      let made = UUID().uuidString
      requestIDs[operationID] = made
      return made
    }

    /// Forgets the session's operations and takes down its own prompt.
    private func cleanup() async {
      let prompts = Array(requestIDs.values)
      let waiting = Array(requestIDs.keys)
      sessionEnded = true
      scs.clear()
      travelAccess.removeAll()
      readCancellation?.trip()
      signingRead = nil
      selectedSigningOffer = nil
      for token in credentialCancellations.values { token.trip() }
      credentialCancellations.removeAll()
      registrations.removeAll()
      signedWithHold.removeAll()
      await TravelDisclosure.shared.cancel(session: session, operation: nil)
      pin1ByOperation.removeAll(keepingCapacity: false)
      pin2ByOperation.removeAll(keepingCapacity: false)
      requestIDs.removeAll(keepingCapacity: false)
      promptedOperations.removeAll(keepingCapacity: false)
      for operationID in waiting {
        await endUnlockWait(operationID)
      }
      for requestID in prompts {
        await inbox.cancel(requestID)
      }
    }
  }
#endif
