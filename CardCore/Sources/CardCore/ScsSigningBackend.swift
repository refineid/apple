// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The signing seam behind the SCS protocol surface.
///
/// The dispatcher and the transaction flow are pure protocol logic;
/// everything that touches a card - certificates, key algorithms, the
/// PIN-gated sign itself - crosses this seam. The production backend
/// drives a card session; tests supply canned material so the whole
/// protocol surface is exercised without hardware.
public protocol ScsSigningBackend {
  /// An isolated service can restrict the origin before transaction dispatch.
  var requiredOrigin: String? { get }

  /// One local selection across certificate reads, approval and execution.
  /// A missing binding cannot start or resume an operation.
  var documentBinding: ScsDocumentBinding? { get }

  /// The DER certificate chain for `purpose`, leaf first.
  func certificateChain(for purpose: ScsSignPurpose) -> [Data]

  /// Derive the algorithm from the selected leaf without another reader session.
  func keyAlgorithm(for leaf: Data) -> ScsKeyAlgorithm?

  /// Signs `request` with the `purpose` key after hashing its data.
  /// Throws `ScsBackendFailure` so the protocol layer can answer the
  /// specified reason code.
  ///
  /// The request carries the origin the signature was asked for, which
  /// only the backend can put in front of the end user, so the origin
  /// travels with the sign rather than being re-read from the request
  /// later.
  func sign(_ request: ScsSignRequest) throws -> Data
}

extension ScsSigningBackend {
  /// General-purpose listeners serve origins admitted by the dispatcher.
  public var requiredOrigin: String? { nil }
}
