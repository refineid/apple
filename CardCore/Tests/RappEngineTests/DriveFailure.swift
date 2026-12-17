// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Why a drive step did not give the step the test expected.
internal struct DriveFailure: Error, CustomStringConvertible {
  internal let description: String
}
