// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Why a vendored vector could not be read.
internal enum CorpusError: Error {
  case invalidHex
  case missingHandshake(name: String)
  case notAMap(String)
}
