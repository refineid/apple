// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Credential profiles the registry admits.
internal enum ProfileName: String, CaseIterable, Equatable {
  case authentication = "fi.refineid.authentication"
  case cardStatus = "fi.refineid.card-status"
  case documentSigning = "fi.refineid.document-signing"

  /// Registration order exposed by the profile list API.
  internal static let allCases: [Self] = [.cardStatus, .authentication, .documentSigning]
}
