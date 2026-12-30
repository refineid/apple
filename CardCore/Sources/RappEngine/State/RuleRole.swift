// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// The role a transition rule applies to (RAPP v26.12.29 formal state model,
/// `semantics.roles`).
internal enum RuleRole: String, CaseIterable, Sendable {
  case both = "both"
  case custodian = "custodian"
  case requester = "requester"

  /// Preserve the order of the role table in the formal model.
  internal static let allCases: [Self] = [.requester, .custodian, .both]

  /// Whether an endpoint in `role` implements rules carrying this value.
  internal func includes(_ role: EndpointRole) -> Bool {
    switch self {
    case .both:
      true

    case .requester:
      role == .requester

    case .custodian:
      role == .proxy
    }
  }
}
