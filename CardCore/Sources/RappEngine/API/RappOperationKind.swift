// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// A typed card operation.
public enum RappOperationKind: Sendable {
  case batchSignDocuments
  case browserAuthenticate
  case inspectCard
  case readAuthenticationCertificate
  case readIdentity
  case readSignatureCertificate
  case readTravel
  case scsSign
  case signDocument
  case webEidAuthenticate
}
