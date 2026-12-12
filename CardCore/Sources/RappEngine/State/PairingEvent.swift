// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

// The cases are transcribed in the order the formal model lists them, so the
// tables read line for line against the document. Alphabetising them would
// break the correspondence the bidirectional conformance test protects.
// swiftlint:disable sorted_enum_cases

/// Pairing component event.
///
/// Raw values are the formal model's event names, so a Swift case and a model
/// rule are compared without a translation table.
internal enum PairingEvent: String, CaseIterable, Sendable {
  case startPairing = "start_pairing"
  case offerExpiredOrCancelled = "offer_expired_or_cancelled"
  case attemptStarted = "attempt_started"
  case codeEntered = "code_entered"
  /// On the requester: the endpoint opened did not take the code, because
  /// its custodian refused it or it served no offer the requester could try.
  case attemptFailed = "attempt_failed"
  /// On the custodian: a pairing connection it cannot admit, because an
  /// attempt is active or the 500 ms spacing has not passed.
  case attemptRefused = "attempt_refused"
  /// On the requester: the endpoint opened answered `pairing-busy`.
  case candidateBusy = "candidate_busy"
  /// Every custodian the requester tried refused the code, or answered busy
  /// at the connection limit, and no endpoint is left to open.
  case lastCandidateFailed = "last_candidate_failed"
  /// No endpoint served an offer the requester could try, and its search
  /// ended.
  case noCustodianTried = "no_custodian_tried"
  /// Remote use stopped being available during the requester's search: a
  /// card in a reader attached to it, or the holder turned remote use off.
  /// The search ends; the code entry is offered again once remote use
  /// resumes.
  case searchInterrupted = "search_interrupted"
  case keyConfirmed = "key_confirmed"
  case handshakeAuthenticated = "handshake_authenticated"
  case handshakeFailed = "handshake_failed"
  case helloVerified = "hello_verified"
  /// Raised once the atomic store succeeded; a failed store raises
  /// ``pairRecordStoreFailed`` in its place.
  case bothConfirmed = "both_confirmed"
  /// Also a `pairing.stored` naming another `pair_id`.
  case deniedAbortedOrTimedOut = "denied_aborted_or_timed_out"
  /// Both `pairing.confirm` messages arrived and the atomic store failed:
  /// nothing is stored and no `pairing.stored` is sent (§4.3 item 4).
  case pairRecordStoreFailed = "pair_record_store_failed"
  case peerStorageConfirmed = "peer_storage_confirmed"
  /// Produced by the session machine entering healthy.
  case sessionHealthy = "session_healthy"
  /// Produced by the session machine entering closed.
  case sessionClosed = "session_closed"
  /// The local user forgot the pairing; destroys the record and keys
  /// immediately after a best-effort `pairing_revoked` close on any open
  /// session.
  case forgetPairing = "forget_pairing"
  /// `session.close` with reason `pairing_revoked`.
  case peerRevocationNotice = "peer_revocation_notice"
  /// Produced in place of `session_closed` on a custodian whose session the
  /// requester closed with reason `service_withdrawn`: the computer withdrew
  /// (§4.5 item 9).
  case peerWithdrawalNotice = "peer_withdrawal_notice"
}

// swiftlint:enable sorted_enum_cases
