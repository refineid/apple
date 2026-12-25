// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

/// Synthetic observations inside the validity window of the existing test certificates.
internal struct DocumentFixture {
  private static let startOf2026: TimeInterval = 1_767_225_600
  internal static let observation = Date(timeIntervalSince1970: startOf2026)

  internal let certificates: DocumentCertificates?
  internal let status: PinStatus?
  internal var kind: DocumentKind = .finnishCitizenV40
  internal var lifecycle: DocumentLifecycle = .ready
  internal var activation: ActivationReadiness = .alreadyActivated
  internal var date: Date = Self.observation

  internal var source: DocumentSource? {
    DocumentSource(
      local: LocalReaderID(), kind: kind, lifecycle: lifecycle,
      certificates: certificates, pinStatus: status, activation: activation, at: date)
  }

  internal static func leaf(
    _ kind: WebEidTestCertificateFactory.KeyKind,
    role: CardSigningKey
  ) throws -> CertBundle {
    let usage =
      role == .authentication
      ? WebEidTestCertificateFactory.digitalSignatureUsage
      : WebEidTestCertificateFactory.nonRepudiationUsage
    let encoded = try WebEidTestCertificateFactory.makeSelfSignedCertificate(
      privateKey: WebEidTestCertificateFactory.makeEphemeralKey(kind),
      kind: kind, keyUsageByte: usage)
    return try #require(CertBundle(leafDER: encoded, issuerDER: nil, role: role))
  }

  internal static func certificates() throws -> DocumentCertificates {
    let auth = try leaf(.ecP384, role: .authentication)
    let signing = try leaf(.ecP384, role: .qualifiedSignature)
    return try #require(DocumentCertificates(auth: auth, signing: [signing]))
  }

  internal static func remaining(_ value: UInt8) throws -> RetryProbeOutcome {
    .remaining(try #require(RetryCount(attemptsRemaining: value)))
  }

  internal static func status(
    pin1: RetryProbeOutcome,
    pin2: RetryProbeOutcome,
    puk: RetryProbeOutcome
  ) -> PinStatus {
    PinStatus(report: CredentialProbeReport(pin1: pin1, pin2: pin2, puk: puk, numbering: .citizen))
  }

  internal static func status(pin1: RetryProbeOutcome, pin2: RetryProbeOutcome) -> PinStatus {
    status(pin1: pin1, pin2: pin2, puk: .noInformation)
  }
}
