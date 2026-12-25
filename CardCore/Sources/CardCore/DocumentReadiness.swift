// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What a single source can offer at observation time.
///
/// Discovery never authorizes a key operation. The reader rechecks its
/// live binding and the required credential before any attempt is spent.
public struct DocumentReadiness: Equatable, Sendable {
  /// Authentication is available with the source's authentication leaf.
  public let canAuthenticate: Bool

  /// Signing is available with at least one current signing leaf.
  public let canSign: Bool

  /// A local activation preflight found a pending step.
  public let canActivate: Bool

  internal init(
    certificates: DocumentCertificates?,
    at date: Date,
    authentication: Bool,
    signing: Bool,
    activation: Bool
  ) {
    canAuthenticate = authentication && certificates?.auth?.isCurrent(at: date) == true
    canSign = signing && certificates?.signing.contains { $0.isCurrent(at: date) } == true
    canActivate = activation
  }
}
