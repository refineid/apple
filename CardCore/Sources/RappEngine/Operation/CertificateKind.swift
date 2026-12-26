// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Which certificate a `read_certificate` selects (RAPP v26.12.26 §9.2,
/// §9.3).
internal enum CertificateKind: String, CaseIterable, Equatable, Sendable {
  case authentication = "authentication"
  case signature = "signature"
}
