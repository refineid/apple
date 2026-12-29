// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Translations between the public vocabulary and the engine's own.
///
/// The public names are the ones callers already wrote against, so they are
/// kept even where the engine spells a value differently.
extension RappOperationKind {
  internal init(_ operation: CardOperation) {
    switch operation {
    case .inspectCard:
      self = .inspectCard

    case .readTravel:
      self = .readTravel

    case .readIdentity:
      self = .readIdentity

    case .readCertificate(.authentication):
      self = .readAuthenticationCertificate
    case .readCertificate(.signature):
      self = .readSignatureCertificate

    case .browserAuthenticate:
      self = .browserAuthenticate
    case .webEidAuthenticate:
      self = .webEidAuthenticate

    case .scsSign:
      self = .scsSign

    case .signDocument:
      self = .signDocument

    case .batchSignDocuments:
      self = .batchSignDocuments
    }
  }
}
