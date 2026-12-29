// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && canImport(RappEngine)
  import Foundation
  import RappEngine

  /// An isolated browser host and virtual phone for simulator integration.
  public final class VirtualScsSession: Sendable {
    /// The backend owns both in-memory peers throughout the session.
    public let backend: ScsPairedSigningBackend

    /// Generate new virtual card and pairing keys without touching the device vault.
    public init(origin: String) throws {
      let reader = try VirtualScsReader(origin: origin)
      guard let binding = reader.documentBinding,
        let authentication = reader.certificateChain(for: .authentication).first,
        let qualified = reader.certificateChain(for: .qualified).first
      else { throw ScsRemoteSignature.refused }
      let link = try VirtualScsLink(
        reader: reader, authentication: authentication, qualified: qualified)
      backend = try ScsPairedSigningBackend(
        origin: origin, authentication: authentication, qualified: qualified, binding: binding,
        isCurrent: { link.isCurrent }, exchange: { try link.exchange($0) })
    }
  }
#endif
