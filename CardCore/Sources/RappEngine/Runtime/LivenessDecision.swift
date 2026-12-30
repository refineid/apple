// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// What a liveness poll asks the session to do.
internal enum LivenessDecision: Equatable {
  /// The tracker was already closed.
  case alreadyClosed
  /// Thirty seconds passed without any message. The session is over.
  case closeSession
  /// Nothing is due.
  case noAction
  /// Send a ping carrying this challenge.
  case sendPing(PingChallenge)
}
