// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The result of a rule that fired: the next state and the ordered actions.
internal struct RappTransition<State: Equatable & Sendable>: Sendable, Equatable {
  internal let state: State
  internal let actions: [RappAction]
}
