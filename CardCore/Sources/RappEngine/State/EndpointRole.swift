// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The endpoint's role in a pairing.
///
/// Every rule in the formal model names the role or roles that implement it,
/// so an endpoint runs exactly the projection belonging to it.
internal enum EndpointRole: String, CaseIterable, Sendable {
  case proxy = "proxy"
  case requester = "requester"

  /// Preserve the order of the formal model independently of declaration order.
  internal static let allCases: [Self] = [.requester, .proxy]
}
