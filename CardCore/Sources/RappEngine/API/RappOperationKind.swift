// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

// The cases are ordered as the specification registers the operations, so the
// source reads line for line against the document.
// swiftlint:disable sorted_enum_cases

/// A typed card operation.
public enum RappOperationKind: Sendable {
  case inspectCard
  case readIdentity
  case readTravel
  case readAuthenticationCertificate
  case readSignatureCertificate
  case browserAuthenticate
  case webEidAuthenticate
  case signDocument
  case batchSignDocuments
}

// swiftlint:enable sorted_enum_cases
