// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation

/// One session over a stored pairing (RAPP v26.11.8 §6.3, §7.1 items 5 to
/// 7).
///
/// The session authenticates the pairing's keys with `Noise_KK`, then the
/// custodian sends `session.ready` with its display name and the requester
/// verifies it and answers with `session.hello` carrying its own, and the
/// session carries operations until it closes. Closing spends the bridge.
public final class RappSessionBridge: @unchecked Sendable {
  /// Where the session has reached.
  private enum Phase {
    case handshaking(SessionHandshake)
    case authenticating(SessionAuthentication)
    /// This endpoint sent a close before `session.ready` was settled and
    /// waits for its echo (§7.1 item 7).
    case closing(SessionAuthentication)
    case established(EstablishedSession)
    case closed
  }

  private let lock = NSLock()
  private let pair: RappPairRecord
  private var phase: Phase

  private init(pair: RappPairRecord, handshake: SessionHandshake) {
    self.pair = pair
    self.phase = .handshaking(handshake)
  }

  /// Opens a session as the requester, after an explicit local user action,
  /// bound to the connection's `transportProfile`.
  ///
  /// - Throws: ``RappBindingError/InvalidInput`` when the stored pairing is
  ///   not this endpoint's or the profile is unregistered,
  ///   ``RappBindingError/StorageUnconfirmed`` for a record the peer never
  ///   confirmed, and ``RappBindingError/ProtocolFailure`` when the
  ///   handshake cannot start.
  public static func beginRequester(
    pair: RappPairRecord, transportProfile: String
  ) throws -> RappSessionBridge {
    try mapping {
      RappSessionBridge(
        pair: pair,
        handshake: try SessionHandshake.beginRequester(
          pair: try pair.record, transportProfile: transportProfile, intent: ExplicitUserIntent()))
    }
  }

  /// Answers one incoming connection as the custodian, bound to the
  /// connection's `transportProfile`.
  ///
  /// - Throws: ``RappBindingError/InvalidInput`` when the stored pairing is
  ///   not this endpoint's or the profile is unregistered, and
  ///   ``RappBindingError/StorageUnconfirmed`` for a record the peer never
  ///   confirmed.
  public static func beginProxy(
    pair: RappPairRecord, transportProfile: String
  ) throws -> RappSessionBridge {
    try mapping {
      RappSessionBridge(
        pair: pair,
        handshake: try SessionHandshake.beginProxy(
          pair: try pair.record, transportProfile: transportProfile))
    }
  }

  /// Runs an engine step, naming its failure in the public vocabulary.
  private static func mapping<Value>(_ body: () throws -> Value) throws -> Value {
    do {
      return try body()
    } catch let error as RappBindingError {
      throw error
    } catch let error as SessionError {
      throw bindingError(error)
    } catch {
      throw RappBindingError.ProtocolFailure
    }
  }

  /// Names a session failure in the public vocabulary.
  private static func bindingError(_ error: SessionError) -> RappBindingError {
    switch error {
    case .roleViolation, .unregisteredTransport:
      .InvalidInput

    case .closed, .duplicateReady, .readyIncomplete:
      .WrongPhase

    case .storageUnconfirmed:
      .StorageUnconfirmed

    default:
      .ProtocolFailure
    }
  }

  /// The next handshake frame for this role.
  ///
  /// - Throws: ``RappBindingError/WrongPhase`` outside the handshake.
  public func writeHandshakeFrame() throws -> Data {
    try locked {
      guard case .handshaking(var handshake) = phase else { throw RappBindingError.WrongPhase }
      defer { phase = .handshaking(handshake) }
      return try Self.mapping { try handshake.writeMessage() }
    }
  }

  /// Consumes one handshake frame from the peer.
  ///
  /// - Throws: ``RappBindingError/ProtocolFailure`` when the frame does not
  ///   verify.
  public func readHandshakeFrame(bytes: Data) throws {
    try locked {
      guard case .handshaking(var handshake) = phase else { throw RappBindingError.WrongPhase }
      defer { phase = .handshaking(handshake) }
      try Self.mapping { try handshake.readMessage(bytes) }
    }
  }

  /// Whether the handshake has finished.
  public func handshakeComplete() throws -> Bool {
    try locked {
      guard case .handshaking(let handshake) = phase else { throw RappBindingError.WrongPhase }
      return handshake.isComplete
    }
  }

  /// Moves from the handshake to `session.ready`: the custodian sends it,
  /// the requester verifies it.
  ///
  /// - Throws: ``RappBindingError/WrongPhase`` before the handshake finished.
  public func enterAuthentication() throws {
    try locked {
      guard case .handshaking(let handshake) = phase else { throw RappBindingError.WrongPhase }
      phase = .authenticating(try Self.mapping { try handshake.intoAuthentication() })
    }
  }

  /// The custodian's `session.ready`: the exact session parameters with a
  /// fresh random nonce and `displayName`, the custodian's current name
  /// (§4.3 item 4).
  ///
  /// Then call ``enterEstablished()``.
  ///
  /// - Throws: ``RappBindingError/WrongPhase`` outside authentication, on a
  /// requester, or on a second ready.
  public func sendReady(nonce: Data, displayName: RappDisplayName) throws -> Data {
    try locked {
      guard case .authenticating(var authentication) = phase else {
        throw RappBindingError.WrongPhase
      }
      defer { phase = .authenticating(authentication) }
      return try Self.mapping {
        try authentication.sendReady(nonce: nonce, displayName: displayName)
      }
    }
  }

  /// The requester reads the custodian's first message (§7.1 item 5);
  /// `displayName` is the requester's current name for its `session.hello`.
  ///
  /// On ``RappReadyOutcome/verified(peerDisplayName:hello:)`` release the
  /// hello and call ``enterEstablished()``; on
  /// ``RappReadyOutcome/violationClosed(notice:)`` with a notice, wait for
  /// its echo with ``receiveCloseEcho(bytes:)``; every other outcome ends the
  /// session. The pairing stays unless the custodian closed with
  /// `pairingRevoked`.
  ///
  /// - Throws: ``RappBindingError/WrongPhase`` outside authentication, on
  /// the custodian, or for a revoked record.
  public func receiveReady(bytes: Data, displayName: RappDisplayName) throws -> RappReadyOutcome {
    let outcome = try pair.whileServing { try readReady(bytes: bytes, displayName: displayName) }
    guard let outcome else { throw RappBindingError.WrongPhase }
    return outcome
  }

  private func readReady(bytes: Data, displayName: RappDisplayName) throws -> RappReadyOutcome {
    try locked {
      guard case .authenticating(var authentication) = phase else {
        throw RappBindingError.WrongPhase
      }
      let outcome: RappReadyOutcome
      do {
        outcome = try authentication.receiveReady(bytes, displayName: displayName)
      } catch {
        throw RappBindingError.WrongPhase
      }
      switch outcome {
      case .verified:
        phase = .authenticating(authentication)

      case .violationClosed(notice: .some):
        phase = .closing(authentication)

      case .violationClosed(notice: .none), .peerClosed, .integrityFailure:
        phase = .closed
      }
      return outcome
    }
  }

  /// Reads one frame while this endpoint waits for the echo of the close it
  /// sent before the session was established (§7.1 item 7).
  public func receiveCloseEcho(bytes: Data) -> RappCloseEcho {
    locked {
      guard case .closing(var authentication) = phase else { return .ended }
      let echo = authentication.receiveCloseEcho(bytes)
      phase = echo == .ignored ? .closing(authentication) : .closed
      return echo
    }
  }

  /// Promotes the session to healthy once the custodian sent, or the
  /// requester verified, `session.ready`.
  ///
  /// - Throws: ``RappBindingError/WrongPhase`` before that, or for a
  ///   forgotten record.
  public func enterEstablished() throws {
    let entered: Void? = try pair.whileServing { try establish() }
    guard entered != nil else { throw RappBindingError.WrongPhase }
  }

  private func establish() throws {
    try locked {
      guard case .authenticating(let authentication) = phase else {
        throw RappBindingError.WrongPhase
      }
      phase = .established(try Self.mapping { try authentication.intoEstablished() })
    }
  }

  /// Whether `session.ready` produced a healthy session.
  public func isEstablished() -> Bool {
    locked {
      guard case .established(let session) = phase else { return false }
      return session.isOpen
    }
  }

  /// Closes the session and spends the bridge; the pairing stays.
  public func closeSession() {
    locked { phase = .closed }
  }

  /// The established session, for the operation bridge built over it.
  internal func takeEstablished() throws -> (session: EstablishedSession, pair: PairRecord) {
    try locked {
      guard case .established(let session) = phase else { throw RappBindingError.WrongPhase }
      return (session, try pair.record)
    }
  }

  private func locked<Value>(_ body: () throws -> Value) rethrows -> Value {
    lock.lock()
    defer { lock.unlock() }
    return try body()
  }
}
