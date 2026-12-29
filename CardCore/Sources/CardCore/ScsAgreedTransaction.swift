// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// One agreed SCS transaction awaiting its `execute` (DVV SCS
/// specification v1.3 §2.7).
internal struct ScsAgreedTransaction: Sendable {
  /// One deadline covers selection, the transaction slot and authorization.
  internal struct Lifetime: Sendable {
    internal let createdAt: Date
    internal let deadline: DispatchTime
  }

  /// Correlates the expiry callback with this agreement only.
  internal let generation = UUID()

  /// The agreed A256GCM transaction key.
  internal let key: SymmetricKey

  /// The Origin that began the transaction; `execute` must match.
  internal let origin: String

  /// The local document selected when the agreement began.
  internal let binding: ScsDocumentBinding

  /// The card key the selector chose at `begin`.
  internal let purpose: ScsSignPurpose

  /// Exact signing identity chosen before the first signature.
  internal let fingerprint: SHA256.Digest
  internal let algorithm: ScsKeyAlgorithm

  /// The service's base64 agreement key, which the authentication
  /// challenge must be bound to.
  internal let serverKey: String

  internal let lifetime: Lifetime

  /// Recheck both the selected reader and the deadline after blocking work.
  internal func isCurrent(on backend: any ScsSigningBackend) -> Bool {
    backend.documentBinding == binding && DispatchTime.now() < lifetime.deadline
  }

  /// Keep the exact leaf even on a source that can offer several keys.
  internal func confirmedChain(_ backend: any ScsSigningBackend) -> [Data] {
    guard backend.documentBinding == binding else { return [] }
    let chain = backend.certificateChain(for: purpose)
    guard let leaf = chain.first, SHA256.hash(data: leaf) == fingerprint,
      backend.keyAlgorithm(for: leaf) == algorithm,
      backend.documentBinding == binding
    else { return [] }
    return chain
  }
}
