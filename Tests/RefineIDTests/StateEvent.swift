// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

@testable import RefineIDTestHost

internal struct StateEvent: Hashable {
  internal let state: CardSetupStateMachine.State
  internal let event: CardSetupStateMachine.Event
}
