// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore

/// Typed failure returned by ``WebEidCardRunner`` during card inspection or execution.
internal enum WebEidCardFailure: Error, Equatable, Sendable {
  case cardError
  case certificateMismatch
  case certificateUnavailable
  case invalidated
  case invalidPinEntry
  case noCard
  case pin2RequiresChangeBeforeSigning
  case pinBlocked
  case pinRejected(remaining: RetryCount)
  case protocolViolation
  case retryFloorRefused(verdict: RetryFloorVerdict, remaining: RetryCount?)
  case unsupportedAlgorithm
  case userCancelled
}
