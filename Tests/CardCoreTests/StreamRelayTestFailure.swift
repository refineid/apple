// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Why a stream loopback did not complete.
internal enum StreamRelayTestFailure: Error, Equatable {
  /// The listener never reported ready, with its last state.
  case listenerNeverReady(state: String)
  case noFrame
}
