// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Whether the custodian's device has its lock screen up.
@MainActor
internal protocol CustodianLockState {
  var isLocked: Bool { get }
}
