// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Security

/// Zero-PII summary of one certificate read from a card slot.
///
/// Reports only slot name, DER byte count, key profile, and CA/leaf role
/// without extracting holder names, subject DNs, or certificate serials.
public struct HarnessCertificateSummary: Equatable, Sendable {
  /// Card slot where the certificate was found.
  public let slot: CertificateSlot

  /// DER byte length of the certificate.
  public let byteCount: Int

  /// Resolved public-key profile label (for example `rsa2048`, `ecdsaP384`).
  public let keyProfileLabel: String

  /// Whether the certificate asserts `BasicConstraints CA=TRUE`.
  public let isAuthority: Bool

  /// Builds a sanitized summary from raw DER bytes.
  public init(slot: CertificateSlot, der: Data) {
    self.slot = slot
    self.byteCount = der.count
    let facts = CertificateFacts(der: der)
    self.isAuthority = facts?.isCertificateAuthority ?? false
    if let certificate = SecCertificateCreateWithData(nil, der as CFData),
      let profile = CardKeyProfile.resolve(fromCertificate: certificate)
    {
      self.keyProfileLabel = Self.label(for: profile)
    } else {
      self.keyProfileLabel = "other"
    }
  }

  /// Stable human-readable slot label.
  public static func slotLabel(_ slot: CertificateSlot) -> String {
    switch slot {
    case .authentication:
      "auth"

    case .issuing:
      "issuing"

    case .qualifiedSignature:
      "qualified"

    case .root:
      "root"

    case .secondAuthentication:
      "auth2"

    case .secondQualifiedSignature:
      "qualified2"
    }
  }

  private static func label(for profile: CardKeyProfile) -> String {
    switch profile {
    case .ecdsaP256:
      "ecdsaP256"

    case .ecdsaP384:
      "ecdsaP384"

    case .rsa2048:
      "rsa2048"

    case .rsa3072:
      "rsa3072"
    }
  }

  /// Formats one compact zero-PII descriptor (`auth(1234B,rsa2048,leaf)`).
  public func formattedToken() -> String {
    let role = isAuthority ? "ca" : "leaf"
    return "\(Self.slotLabel(slot))(\(byteCount)B,\(keyProfileLabel),\(role))"
  }
}
