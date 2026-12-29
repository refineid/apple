// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension CardOperationResult {
  /// Whether this output can answer the operation that was requested.
  internal func answers(_ operation: CardOperation) -> Bool {
    switch (self, operation) {
    case (.inspection, .inspectCard),
      (.identity, .readIdentity),
      (.certificate, .readCertificate),
      (.signature, .browserAuthenticate),
      (.signature, .webEidAuthenticate),
      (.signature, .signDocument):
      true

    case (.signature(let signature), .scsSign(let request)):
      signature.count == request.keyProfile.engineProfile.signatureBytes

    case (.travel(let manifest), .readTravel(let request)):
      manifest.answers(request)

    case (.signatures(let signatures), .batchSignDocuments(_, _, _, let digests)):
      signatures.count == digests.count

    default:
      false
    }
  }
}
