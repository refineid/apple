// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Transport instrumentation for idempotent file and status queries.
///
/// Receives no response payload. Credential-bearing commands do not use
/// CommandApdu, and signing and authentication payloads are excluded.
public protocol CardReadObserver: CardChannel {
  /// One logical read after joining any transport continuations.
  func completedRead(_ command: CommandApdu, count: Int, status: StatusWord)
}
