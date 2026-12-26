// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What a single source can offer at observation time.
///
/// Discovery never authorizes a key operation. The reader rechecks its
/// live binding and the required credential before any attempt is spent.
public struct DocumentReadiness: Equatable, Sendable {
  private enum State: Equatable, Sendable {
    case unavailable
    case activation
    case eligible(DocumentCertificates)
  }

  internal static let unavailable = Self(state: .unavailable)
  internal static let activation = Self(state: .activation)

  private let state: State

  /// Only the current leaves eligible on this source at observation time.
  public var eligibleCertificates: DocumentCertificates? {
    guard case .eligible(let leaves) = state else { return nil }
    return leaves
  }

  /// Authentication is available with the source's authentication leaf.
  public var canAuthenticate: Bool { eligibleCertificates?.auth != nil }

  /// Signing is available with at least one current signing leaf.
  public var canSign: Bool { eligibleCertificates?.signing.isEmpty == false }

  /// A local activation preflight found a pending step.
  public var canActivate: Bool { state == .activation }

  private init(state: State) {
    self.state = state
  }

  /// Filter a validated inventory before exposing any operation to a consumer.
  private init(auth: CertBundle?, signing: [CertBundle], at date: Date) {
    let current = DocumentCertificates(
      auth: auth.flatMap { $0.isCurrent(at: date) ? $0 : nil },
      signing: signing.filter { $0.isCurrent(at: date) })
    state = current.map(State.eligible) ?? .unavailable
  }

  internal init(
    local inventory: DocumentCertificates?, kind: DocumentKind, status: PinStatus?, at date: Date
  ) {
    guard let inventory, let status else {
      self = .unavailable
      return
    }
    let capabilities = kind.capabilities
    let authenticate = capabilities.canAuthenticate && status.permits(.authentication, on: kind)
    let sign = capabilities.canSignDocuments && status.permits(.qualifiedSignature, on: kind)
    self.init(
      auth: authenticate ? inventory.auth : nil,
      signing: sign ? inventory.signing : [], at: date)
  }

  /// RAPP presence confirms only the authentication leaf.
  internal init(confirmedAuthentication inventory: DocumentCertificates, at date: Date) {
    self.init(auth: inventory.auth, signing: [], at: date)
  }
}
