// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Rejection of a field that failed its registered validation.
internal enum MessageFieldError: Error, Equatable {
  case invalidField(String)
}
