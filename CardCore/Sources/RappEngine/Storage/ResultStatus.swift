// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// `operation-status-val` (RAPP v26.12.29 §7.1).
internal enum ResultStatus: String, Equatable {
  case cancelled = "cancelled"
  case completed = "completed"
  case rejected = "rejected"
}
