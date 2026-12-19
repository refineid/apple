// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoKit
import Foundation
import Security

/// Contact-interface hardware verification operations.
extension HarnessCardActions {
  /// Inspects a contact card: `EF.DIR`, PKCS#15 selection, credential numbering,
  /// `EF.TokenInfo` description (no serials), and PIN1/PIN2/PUK probes.
  public static func inspectContact(
    over channel: any CardChannel,
    answerToReset: Data?
  ) throws -> String {
    let operations = CardOperations(channel: channel)
    let directory = try? operations.readApplicationDirectory()
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    let report = try operations.probeCredentials(includingPuk: true)
    let tokenDescription = (try? operations.readTokenDescription()).flatMap(\.self)

    var parts: [String] = []
    if let answerToReset, let parsed = AnswerToReset(bytes: answerToReset),
      let model = FineidCardModel.classify(answerToReset: parsed)
    {
      parts.append("model=\"\(model.displayName)\"")
    }
    if let directory {
      let labels = directory.entries.compactMap(\.label)
      if !labels.isEmpty {
        parts.append("efDir=[\(labels.joined(separator: ","))]")
      }
    }
    if let tokenDescription, !tokenDescription.isEmpty {
      parts.append("token=\"\(tokenDescription)\"")
    }
    parts.append("numbering=\(formatNumbering(numbering))")
    parts.append("pin1=\(formatRetry(report.pin1))")
    parts.append("pin2=\(formatRetry(report.pin2))")
    parts.append("puk=\(formatRetry(report.puk))")
    if numbering == .estonian2025 {
      parts.append("pin2RequiresChange=\(report.pin2RequiresChangeBeforeSigning)")
    }
    return parts.joined(separator: " ")
  }

  /// Reads all present certificates across ``CertificateSlot/allCases`` and
  /// returns sanitized summaries (slot, byte count, key profile, CA/leaf role).
  public static func readCertificates(
    over operations: CardOperations
  ) throws -> [HarnessCertificateSummary] {
    try operations.selectCardApplication()
    _ = try operations.resolveCredentialReferences()
    var summaries: [HarnessCertificateSummary] = []
    for slot in CertificateSlot.allCases {
      if let der = try? operations.readCertificate(slot), !der.isEmpty {
        summaries.append(HarnessCertificateSummary(slot: slot, der: der))
      }
    }
    return summaries
  }

  /// Reads EstEID 2025 `DF.DD / EF.5007` with confirmed EOF and returns only
  /// a masked presence confirmation (never the document number).
  public static func verifyEstonian2025DocumentNumberPresence(
    over operations: CardOperations
  ) throws -> String {
    _ = try operations.readEstonian2025DocumentNumber()
    return "EF.5007 present (confirmed EOF, masked)"
  }

  /// Unblocks `role` over contact using `puk` and `newPin` after enforcing the
  /// PUK retry floor.
  public static func unblockContact(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let operations = CardOperations(channel: channel)
    _ = try? operations.readApplicationDirectory()
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    let lengths = try operations.readCardPinLengths()
    try ensureRetryFloorAllows(role: .puk, on: operations, stepName: "contact.unblock")
    let puk = try credentials.requirePuk()
    switch role {
    case .pin1:
      let entry = try credentials.requirePin1Entry()
      try operations.unblockPin1(
        puk: puk.consumeForSingleTransmission(),
        new: entry.issue().consumeForSingleTransmission(),
        lengths: lengths
      )

    case .pin2:
      let entry = try credentials.requirePin2Entry()
      try operations.unblockPin2(
        puk: puk.consumeForSingleTransmission(),
        new: entry.issue().consumeForSingleTransmission(),
        lengths: lengths
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot unblock PUK role")
    }
    return "unblocked \(role) (\(formatNumbering(numbering)))"
  }

  /// Performs a self-restoring contact PIN change (`original -> alternate -> original`).
  public static func changeContactSelfRestoring(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let operations = CardOperations(channel: channel)
    _ = try? operations.readApplicationDirectory()
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    let lengths = try operations.readCardPinLengths()
    try ensureRetryFloorAllows(role: role, on: operations, stepName: "contact.change")
    switch role {
    case .pin1:
      let original = try credentials.requirePin1Entry()
      let alternate = try credentials.requireAlternatePin1Entry()
      try operations.changePin1(
        current: original.issue().consumeForSingleTransmission(),
        new: alternate.issue().consumeForSingleTransmission(),
        lengths: lengths
      )
      try operations.changePin1(
        current: alternate.issue().consumeForSingleTransmission(),
        new: original.issue().consumeForSingleTransmission(),
        lengths: lengths
      )

    case .pin2:
      let original = try credentials.requirePin2Entry()
      let alternate = try credentials.requireAlternatePin2Entry()
      try operations.changePin2(
        current: original.issue().consumeForSingleTransmission(),
        new: alternate.issue().consumeForSingleTransmission(),
        lengths: lengths
      )
      try operations.changePin2(
        current: alternate.issue().consumeForSingleTransmission(),
        new: original.issue().consumeForSingleTransmission(),
        lengths: lengths
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot change PUK role")
    }
    return "rotated and restored \(role) (\(formatNumbering(numbering)))"
  }

  /// Verifies PIN 1 or PIN 2 over contact after checking the retry floor.
  public static func verifyContactPin(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let operations = CardOperations(channel: channel)
    _ = try? operations.readApplicationDirectory()
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    try ensureRetryFloorAllows(role: role, on: operations, stepName: "contact.verify")
    switch role {
    case .pin1:
      let entry = try credentials.requirePin1Entry()
      try operations.verifyPin1(entry.issue().consumeForSingleTransmission())

    case .pin2:
      let entry = try credentials.requirePin2Entry()
      try operations.verifyPin2(entry.issue().consumeForSingleTransmission())

    case .puk:
      throw HarnessError.invalidUsage("cannot verify PUK role directly")
    }
    return "verified \(role) (\(formatNumbering(numbering)))"
  }

  /// Verifies contact authentication or qualified signing by signing a fixed
  /// synthetic SHA-256 digest and checking the signature with Security.framework
  /// against the card's own public key.
  public static func verifyContactSigning(
    over channel: any CardChannel,
    role: CredentialRole,
    credentials: HarnessCredentialSet
  ) throws -> String {
    let operations = CardOperations(channel: channel)
    _ = try? operations.readApplicationDirectory()
    try operations.selectCardApplication()
    let numbering = try operations.resolveCredentialReferences()
    let slot: CertificateSlot = role == .pin1 ? .authentication : .qualifiedSignature
    let certDer = try operations.readCertificate(slot)
    guard
      let certificate = SecCertificateCreateWithData(nil, certDer as CFData),
      let publicKey = SecCertificateCopyKey(certificate),
      let keyProfile = CardKeyProfile.resolve(fromPublicKey: publicKey)
    else {
      throw HarnessError.stepFailed(step: "contact.sign", detail: "unsupported certificate key")
    }
    let message = Data("refineid-hardware-harness-signing-probe".utf8)
    let digest = Data(SHA256.hash(data: message))
    try ensureRetryFloorAllows(role: role, on: operations, stepName: "contact.sign")
    let rawSignature = try signDigest(
      role: role,
      operations: operations,
      credentials: credentials,
      keyProfile: keyProfile,
      digest: digest
    )
    let verified = verifySignature(
      rawSignature: rawSignature,
      digest: digest,
      publicKey: publicKey,
      profile: keyProfile
    )
    guard verified else {
      throw HarnessError.stepFailed(
        step: "contact.sign",
        detail: "signature verification failed (\(keyProfile), \(rawSignature.count)B)"
      )
    }
    return
      "signed+verified \(role) (\(formatNumbering(numbering)), \(keyProfile), \(rawSignature.count)B)"
  }

  private static func signDigest(
    role: CredentialRole,
    operations: CardOperations,
    credentials: HarnessCredentialSet,
    keyProfile: CardKeyProfile,
    digest: Data
  ) throws -> Data {
    switch role {
    case .pin1:
      let entry = try credentials.requirePin1Entry()
      try operations.verifyPin1(entry.issue().consumeForSingleTransmission())
      return try operations.computeAuthenticationSignature(
        overDigest: digest,
        algorithm: signingAlgorithm(for: keyProfile),
        expectedSignatureLength: keyProfile.expectedSignatureLength
      )

    case .pin2:
      let entry = try credentials.requirePin2Entry()
      try operations.verifyPin2(entry.issue().consumeForSingleTransmission())
      return try operations.computeQualifiedSignature(
        overDigest: digest,
        algorithm: signingAlgorithm(for: keyProfile),
        expectedSignatureLength: keyProfile.expectedSignatureLength
      )

    case .puk:
      throw HarnessError.invalidUsage("cannot sign with PUK role")
    }
  }

  private static func signingAlgorithm(for profile: CardKeyProfile) -> SigningAlgorithm {
    switch profile {
    case .ecdsaP256, .ecdsaP384:
      SigningAlgorithm(hash: .sha256, scheme: .ecdsa)

    case .rsa2048, .rsa3072:
      SigningAlgorithm(hash: .sha256, scheme: .rsaPkcs1)
    }
  }

  private static func verifySignature(
    rawSignature: Data,
    digest: Data,
    publicKey: SecKey,
    profile: CardKeyProfile
  ) -> Bool {
    let algorithm: SecKeyAlgorithm
    let signatureToCheck: Data
    switch profile {
    case .rsa2048, .rsa3072:
      algorithm = .rsaSignatureDigestPKCS1v15SHA256
      signatureToCheck = rawSignature

    case .ecdsaP256, .ecdsaP384:
      algorithm = .ecdsaSignatureDigestX962SHA256
      guard let der = EcdsaSignature.derFromRawConcatenation(rawSignature) else {
        return false
      }
      signatureToCheck = der
    }
    return SecKeyVerifySignature(
      publicKey,
      algorithm,
      digest as CFData,
      signatureToCheck as CFData,
      nil
    )
  }
}
