// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A refused authorization step.
internal enum AuthorizationError: Error, Equatable {
  case approvalMismatch
  case expired
  case invalidResult
  case wrongStage(stage: AuthorizationStage)
}
