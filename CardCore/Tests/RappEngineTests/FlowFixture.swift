// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Fixed values the flow harness records its pairings at.
internal enum FlowFixture {
  /// The moment both records are stamped, so the two sides compare equal.
  internal static let createdAtMilliseconds: UInt64 = 1_000
}
