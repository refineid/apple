// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD
  import CardCore
  import Foundation
  import RappEngine

  /// The registry's Bluetooth half, and the operations the token extension
  /// hands over (CC-71).
  extension PersistentTokenRegistry {
    /// How often a handed-over operation looks again for a session it can
    /// run on while none is up.
    private static let carryPollMilliseconds = 250

    /// The advertiser the session over Bluetooth runs to, while one is up.
    ///
    /// Every client on a Mac shares one Bluetooth connection to a phone, and
    /// its indications, so a pairing link opened beside the session would
    /// write into the session's link; a pairing search leaves it alone.
    internal var bluetoothSessionPeer: UUID? {
      holderOverBluetooth ? bluetoothPeers.preferred : nil
    }

    /// The failure a requester reports for an operation the held session
    /// could not answer.
    internal static func clientError(
      _ error: any Error
    ) -> RappRequesterClientError {
      switch error as? RappHeldRequesterSession.OperationError {
      case .terminal(let reason):
        .terminal(reason)

      case .unexpectedResult:
        .unexpectedResult

      case .protocolViolation:
        .protocolFailure

      case .notEstablished, .closed, nil:
        .transport
      }
    }

    /// Carries a validated client-authentication operation handed over by `RappTokenExtension` (CC-71).
    ///
    /// The token must name the exact phone that published it.
    internal func carry(
      _ request: RappHeldSessionHandoff.Request
    ) async -> RappHeldSessionHandoff.Answer {
      guard Self.followsPhone else {
        #if DEBUG
          DevErrorLog.report("handed-over operation refused: remote use is off", source: .app)
        #endif
        return .failed(.peerNotFound)
      }
      guard !CardPresence.shared.blocksPhone else {
        #if DEBUG
          DevErrorLog.report(
            "handed-over operation refused: a local card overrides the phone", source: .app)
        #endif
        return .failed(.peerNotFound)
      }
      let answerBy = Date().addingTimeInterval(RappHeldSessionHandoff.answerWaitSeconds)
      let deadline = ContinuousClock.now + .seconds(RappHeldSessionHandoff.establishWaitSeconds)
      let poll = Duration.milliseconds(Self.carryPollMilliseconds)
      while ContinuousClock.now < deadline {
        guard !Task.isCancelled, Self.followsPhone, !CardPresence.shared.blocksPhone
        else { return .failed(.peerNotFound) }
        openHolderSession()
        if let selection = DocumentRegistry.shared.remoteSelection {
          guard selection.accepts(request) else { return .failed(.noActivePair) }
          do {
            return .response(try await selection.perform(request.operation, until: answerBy))
          } catch {
            return .failed(Self.clientError(error))
          }
        }
        try? await Task.sleep(for: min(poll, deadline - .now))
      }
      return .failed(.peerNotFound)
    }

    /// Follows the Bluetooth link's steps: Bluetooth found off or refused
    /// stops the Bluetooth dials until the phone's presence or the pairing
    /// changes; in a development build every step goes to the console and
    /// every failure to the error strip.
    internal func bluetoothStep(_ step: RappBleGattTrace) {
      if step == .ended(.bluetoothUnavailable) {
        bluetoothUsable = false
      }
      #if DEBUG
        print("[persistent-token] ble \(step.line)")
        fflush(stdout)
        AppTrace.append("[persistent-token] ble \(step.line)")
        switch step {
        case .ended(let failure) where failure != .cancelled && failure != .disconnected:
          DevErrorLog.report("phone over Bluetooth: \(step.line)", source: .app)

        case .connected(_, let attMtu) where attMtu < RappBleSar.minimumAttMtu:
          DevErrorLog.report("phone over Bluetooth: ATT MTU \(attMtu) too small", source: .app)

        default:
          break
        }
      #endif
    }
  }
#endif
