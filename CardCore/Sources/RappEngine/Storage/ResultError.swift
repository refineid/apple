// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The registered error names of an `error` message and of the `error`
/// field of `operation.result` (RAPP v26.12.29 §10.3).
internal enum ResultError: String, Equatable, CaseIterable {
  case busy = "busy"
  case cardError = "card_error"
  case duplicateOperation = "duplicate_operation"
  case invalidLifetime = "invalid_lifetime"
  case operationExpired = "operation_expired"
  case operationFailed = "operation_failed"
  case retryFloor = "retry_floor"
  case unauthorized = "unauthorized"
  case unsupportedParameter = "unsupported_parameter"
  case userCancelled = "user_cancelled"
}
