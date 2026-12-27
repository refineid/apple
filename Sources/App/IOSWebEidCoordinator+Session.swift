// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
  import CardCore
  import Foundation

  extension IOSWebEidCoordinator {
    internal struct ActiveSession: Equatable {
      internal let request: WebEidBridgeRequest
      internal let numbering: CredentialReferenceSet
      internal let pinLengths: CardPinLengths
      internal let hasStoredCardAccessNumber: Bool
      internal var requiresCardAccessNumberEntry: Bool
      internal var retryMessage: String?
      internal var isBusy: Bool
      #if REFINEID_REMOTE_CARD
        internal var waitingForPhone = false
        internal var phone: RemoteWebEidLogin?
      #endif
    }

    internal enum Phase: Equatable {
      case idle
      case checkForUpdates(UUID)
      case prompting(ActiveSession)
      case blockingNotice(origin: String, title: String, message: String)
      case completed(origin: String, title: String)
    }

    internal struct PrimedContext: Equatable {
      internal let numbering: CredentialReferenceSet
      internal let hasStoredCan: Bool
    }

    #if REFINEID_REMOTE_CARD
      internal enum PhoneLookup {
        case waiting
        case unavailable
        case ready(RemoteWebEidLogin)
      }
    #endif

    /// A delayed dismissal must never cancel a newer Safari request.
    internal var presentedNonce: UUID? {
      guard isPresented, case .prompting(let session) = phase else { return nil }
      return session.request.nonce
    }

    #if REFINEID_REMOTE_CARD
      internal func resolvePhone(for session: ActiveSession, pair: Data) {
        let registry = PersistentTokenRegistry.shared
        let selected = registry.phoneSelectionGeneration
        let arrival = CardPresence.shared.readerCardInsertionGeneration
        resolvePhone(for: session) {
          guard PersistentTokenRegistry.followsPhone, registry.pairedPhoneID == pair,
            registry.phoneSelectionGeneration == selected,
            CardPresence.shared.readerCardInsertionGeneration == arrival,
            !CardPresence.shared.isReaderCardPresent,
            !CardPresence.shared.hasCompletedInitialScan || !CardPresence.shared.blocksPhone,
            registry.identityOffer.rejectedLeaf == nil
          else { return .unavailable }
          if let login = RemoteWebEidLogin.current(for: session.request.command) {
            guard login.selection.pairing.pairID == pair else { return .unavailable }
            return .ready(login)
          }
          if CardPresence.shared.hasCompletedInitialScan { registry.openHolderSession() }
          return .waiting
        }
      }

      /// Only a confirmed login needs a sheet.
      private func resolved(_ lookup: PhoneLookup, for session: ActiveSession) -> Bool {
        switch lookup {
        case .unavailable:
          finishWithError(
            WebEidError(code: .nativeFatal, message: "Remote card unavailable"),
            session: session, showNotice: nil)
        case .ready(let login):
          var confirmed = session
          confirmed.waitingForPhone = false
          confirmed.phone = login
          phase = .prompting(confirmed)
        case .waiting:
          return false
        }
        return true
      }

      /// Safari can wake the iPad before its held session has reconnected.
      ///
      /// Only wait before presenting the origin. Once confirmed, an operation
      /// is never rebound or replayed. Keep the request occupied and cancellable
      /// without showing the local credential fields while discovery runs.
      internal func resolvePhone(
        for session: ActiveSession, lookup: @escaping @MainActor () -> PhoneLookup
      ) {
        let request = session.request
        scheduleExpiry(for: request)
        guard request.expiresAt > Date() else {
          finishWithError(WebEidLabels.timeoutError, session: session, showNotice: nil)
          return
        }
        guard !resolved(lookup(), for: session) else { return }
        let discoverySeconds = 3
        let pollMilliseconds = 100
        let limit = ContinuousClock.now + .seconds(discoverySeconds)
        let poll = Duration.milliseconds(pollMilliseconds)
        var waiting = session
        waiting.waitingForPhone = true
        phase = .prompting(waiting)
        executionTask = Task { [weak self] in
          guard let self else { return }
          defer { executionTask = nil }
          while !Task.isCancelled {
            try? await Task.sleep(for: poll)
            checkExternalCancellation()
            guard case .prompting(let active) = phase, active.request.nonce == request.nonce,
              active.waitingForPhone, !Task.isCancelled
            else { return }
            guard request.expiresAt > Date() else {
              finishWithError(WebEidLabels.timeoutError, session: active, showNotice: nil)
              return
            }
            let status = ContinuousClock.now < limit ? lookup() : .unavailable
            if resolved(status, for: active) { return }
          }
        }
      }
    #endif
  }
#endif
