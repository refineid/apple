// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What the channel reports to its one owner.
public enum PersistentRelayEvent: Sendable {
  case closed(PersistentRelayTransportError)
  case connected
  case frame(Data)
}
