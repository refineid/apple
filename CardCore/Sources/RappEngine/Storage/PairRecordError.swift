// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Rejection of a stored pairing, matching the single coarse failure the
/// binding boundary reports.
internal enum PairRecordError: Error, Equatable {
  case invalidInput
}
