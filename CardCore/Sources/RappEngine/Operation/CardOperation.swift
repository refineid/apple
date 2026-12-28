// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

// The cases are listed in the order the specification registers the
// operations, so the source reads line for line against the document.
// swiftlint:disable sorted_enum_cases

import Foundation

/// The closed set of remote card operations.
///
/// A request describes a user-visible goal. It never carries a raw APDU, a
/// card access number, or a PIN; the authorizer collects those locally.
internal enum CardOperation: Equatable {
  case inspectCard

  case readIdentity
  case readTravel(RappTravelRequest)

  case readCertificate(kind: CertificateKind)

  case browserAuthenticate(
    origin: String, keyProfile: CardKeyProfile, algorithm: SignatureAlgorithm, digest: Data)

  case webEidAuthenticate(
    binding: RappWebEidBinding, keyProfile: CardKeyProfile,
    algorithm: SignatureAlgorithm, digest: Data)

  /// Signs one document, or one package with the files it holds (RAPP
  /// v26.12.28 §9.3).
  case signDocument(
    document: DocumentToSign, keyProfile: CardKeyProfile, algorithm: SignatureAlgorithm,
    digest: Data)

  /// Signs one or more documents under one PIN 2 entry (RAPP v26.12.28
  /// §9.3); names and digests pair up by position.
  case batchSignDocuments(
    documentNames: [String], keyProfile: CardKeyProfile, algorithm: SignatureAlgorithm,
    digests: [Data])

  /// Whether this action requires explicit holder approval, which the
  /// custodian takes before the card command (RAPP v26.12.28 §8.2 items 3
  /// and 6).
  internal var isConsequential: Bool {
    switch self {
    case .browserAuthenticate, .webEidAuthenticate, .signDocument, .batchSignDocuments, .readTravel:
      true

    case .inspectCard, .readIdentity, .readCertificate:
      false
    }
  }

  /// How many documents a batch signs; nil for any other operation.
  internal var batchTotal: Int? {
    guard case .batchSignDocuments(_, _, _, let digests) = self else { return nil }
    return digests.count
  }

  /// The credential profile that owns this action's schema.
  internal var requiredProfile: ProfileName {
    switch self {
    case .inspectCard, .readIdentity, .readTravel:
      .cardStatus

    case .readCertificate(let kind):
      switch kind {
      case .authentication:
        .authentication
      case .signature:
        .documentSigning
      }

    case .browserAuthenticate, .webEidAuthenticate:
      .authentication

    case .signDocument, .batchSignDocuments:
      .documentSigning
    }
  }

  /// The registered wire action name.
  internal var action: String {
    switch self {
    case .inspectCard:
      "inspect_card"

    case .readIdentity:
      "read_identity"
    case .readTravel:
      "read_travel_document"

    case .readCertificate:
      "read_certificate"

    case .browserAuthenticate:
      "browser_authenticate"

    case .webEidAuthenticate:
      "web_eid_authenticate"

    case .signDocument:
      "sign_document"

    case .batchSignDocuments:
      "batch_sign_documents"
    }
  }

  /// The context a PIN prompt shows the holder (§11 item 1).
  internal var context: [String: WireValue] {
    switch self {
    case .inspectCard, .readIdentity, .readCertificate, .readTravel:
      [:]

    case .webEidAuthenticate(let binding, _, _, _):
      ["origin": .text(binding.origin)]

    case .browserAuthenticate(let origin, _, _, _):
      ["origin": .text(origin)]

    case .signDocument(let document, _, _, _):
      document.context

    case .batchSignDocuments(let documentNames, _, _, _):
      ["document_names": .array(documentNames.map(WireValue.text))]
    }
  }

  /// Profile payload, separately bounded from the prompt's context.
  internal var payload: [String: WireValue] {
    switch self {
    case .inspectCard, .readIdentity:
      return [:]

    case .readTravel(let request):
      return request.payload

    case .readCertificate(let kind):
      return ["kind": .text(kind.rawValue)]

    case .webEidAuthenticate(_, let keyProfile, let algorithm, let digest),
      .browserAuthenticate(_, let keyProfile, let algorithm, let digest),
      .signDocument(_, let keyProfile, let algorithm, let digest):
      var values: [String: WireValue] = [
        "key_profile": .text(keyProfile.rawValue),
        "algorithm": .text(algorithm.rawValue),
        "digest": .bytes(digest),
      ]
      if case .webEidAuthenticate(let binding, _, _, _) = self {
        values["certificate_fingerprint"] = .bytes(binding.certificate.storedBytes)
        values["nonce_hash"] = .bytes(binding.nonceHash)
      }
      return values

    case .batchSignDocuments(_, let keyProfile, let algorithm, let digests):
      return [
        "key_profile": .text(keyProfile.rawValue),
        "algorithm": .text(algorithm.rawValue),
        "digests": .array(digests.map(WireValue.bytes)),
      ]
    }
  }

  private static func validateNamedDigest(
    _ displayContext: String,
    _ keyProfile: CardKeyProfile,
    _ algorithm: SignatureAlgorithm,
    _ digest: Data
  ) throws {
    try validateDisplayName(displayContext)
    guard digest.count == algorithm.digestLength else {
      throw CardOperationError.wrongDigestLength
    }
    guard algorithm.supports(keyProfile) else {
      throw CardOperationError.keyAlgorithmMismatch
    }
  }

  /// A name the authorizer shows: within the name bound and not blank.
  internal static func validateDisplayName(_ name: String) throws {
    guard OperationLimit.displayNameBytes.contains(name.utf8.count),
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw CardOperationError.invalidDisplayContext }
  }

  /// Rebuilds an operation from an authenticated request body.
  internal static func from(
    action: String,
    context: [String: WireValue],
    payload: [String: WireValue]
  ) throws -> Self {
    var context = context
    var payload = payload
    let operation: Self
    switch action {
    case "inspect_card":
      operation = .inspectCard

    case "read_identity":
      operation = .readIdentity

    case "read_travel_document":
      operation = .readTravel(try RappTravelRequest.take(&payload))

    case "read_certificate":
      operation = .readCertificate(kind: try takeCertificateKind(&payload))

    case "browser_authenticate":
      operation = .browserAuthenticate(
        origin: try takeOperationText(&context, "origin"),
        keyProfile: try takeKeyProfile(&payload),
        algorithm: try takeAlgorithm(&payload),
        digest: try takeOperationBytes(&payload, "digest"))

    case "web_eid_authenticate":
      operation = .webEidAuthenticate(
        binding: try RappWebEidBinding.take(
          origin: takeOperationText(&context, "origin"), from: &payload),
        keyProfile: try takeKeyProfile(&payload),
        algorithm: try takeAlgorithm(&payload),
        digest: try takeOperationBytes(&payload, "digest"))

    case "sign_document":
      operation = .signDocument(
        document: DocumentToSign(
          name: try takeOperationText(&context, "document_name"),
          containedFiles: try takeContainedFiles(&context)),
        keyProfile: try takeKeyProfile(&payload),
        algorithm: try takeAlgorithm(&payload),
        digest: try takeOperationBytes(&payload, "digest"))

    case "batch_sign_documents":
      operation = .batchSignDocuments(
        documentNames: try takeOperationTextArray(&context, "document_names"),
        keyProfile: try takeKeyProfile(&payload),
        algorithm: try takeAlgorithm(&payload),
        digests: try takeOperationBytesArray(&payload, "digests"))

    default:
      throw CardOperationError.unknownAction
    }
    guard context.isEmpty, payload.isEmpty else { throw CardOperationError.unexpectedField }
    try operation.validate()
    return operation
  }

  /// Rejects an operation whose parameters do not agree with each other.
  internal func validate() throws {
    switch self {
    case .inspectCard, .readIdentity, .readCertificate, .readTravel:
      return

    case .webEidAuthenticate(let binding, let keyProfile, let algorithm, let digest):
      let origin = binding.origin
      guard RappWebOrigin.accepts(origin) else { throw CardOperationError.invalidDisplayContext }
      guard binding.matches(key: keyProfile, algorithm: algorithm, digest: digest)
      else { throw CardOperationError.invalidField(field: "digest") }
      try Self.validateNamedDigest(origin, keyProfile, algorithm, digest)

    case .browserAuthenticate(let origin, let keyProfile, let algorithm, let digest):
      try Self.validateNamedDigest(origin, keyProfile, algorithm, digest)

    case .signDocument(let document, let keyProfile, let algorithm, let digest):
      try Self.validateNamedDigest(document.name, keyProfile, algorithm, digest)

    case .batchSignDocuments(let documentNames, let keyProfile, let algorithm, let digests):
      guard !digests.isEmpty, documentNames.count == digests.count
      else { throw CardOperationError.invalidField(field: "digests") }
      for (name, digest) in zip(documentNames, digests) {
        try Self.validateNamedDigest(name, keyProfile, algorithm, digest)
      }
    }
  }
}

// swiftlint:enable sorted_enum_cases
