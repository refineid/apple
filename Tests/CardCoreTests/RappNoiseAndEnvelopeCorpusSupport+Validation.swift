// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

extension RappNoiseAndEnvelopeCorpusSupport {
  // MARK: Functions

  /// Independently check the envelope shapes in the RAPP v26.12.26 rejection corpus.
  internal static func validateEnvelope(_ value: CBORValue) -> String? {
    guard case .map(let envelope) = value else { return "WrongType { field: \"envelope\" }" }
    if let failure = validateEnvelopeVersion(envelope) {
      return failure
    }
    if let failure = validateEnvelopeIdentity(envelope) {
      return failure
    }
    guard case .text(let type)? = envelope["type"], case .map(let body)? = envelope["body"] else {
      return "WrongType { field: \"body\" }"
    }
    return validateEnvelopeBody(body, type: type)
  }

  private static func validateEnvelopeVersion(_ envelope: [String: CBORValue]) -> String? {
    let allowed: Set<String> = ["version", "session_id", "sequence", "type", "body"]
    guard Set(envelope.keys).isSubset(of: allowed) else { return "UnknownField" }

    guard let version = envelope["version"] else { return "MissingField { field: \"version\" }" }
    guard case .array(let parts) = version else { return "WrongType { field: \"version\" }" }
    guard
      parts == [
        .unsigned(wire.major),
        .unsigned(wire.minor),
        .unsigned(wire.patch),
      ]
    else {
      return "UnsupportedVersion"
    }
    return nil
  }

  private static func validateEnvelopeIdentity(_ envelope: [String: CBORValue]) -> String? {
    guard case .bytes(let sessionID)? = envelope["session_id"] else {
      return "WrongType { field: \"session_id\" }"
    }
    guard sessionID.count == Constants.sessionIDLength else {
      return "WrongLength { field: \"session_id\", expected: 16, got: \(sessionID.count) }"
    }
    guard case .unsigned? = envelope["sequence"] else { return "WrongType { field: \"sequence\" }" }
    guard case .text(let type)? = envelope["type"] else { return "WrongType { field: \"type\" }" }
    guard messageTypes.contains(type) else { return "UnknownMessageType" }
    return nil
  }

  private static func validateEnvelopeBody(_ body: [String: CBORValue], type: String) -> String? {
    switch type {
    case "operation.request":
      return validateOperationRequest(body)

    case "session.ready":
      return validateSessionReady(body)

    case "session.close":
      guard Set(body.keys).isSubset(of: ["reason"]) else { return "UnknownField" }
      guard let reason = body["reason"] else { return "MissingField { field: \"reason\" }" }
      guard case .text = reason else { return "WrongType { field: \"reason\" }" }

    case "liveness.ping", "liveness.pong":
      guard Set(body.keys) == ["challenge"], case .bytes(let challenge)? = body["challenge"],
        challenge.count == Constants.challengeLength
      else { return "WrongType { field: \"body\" }" }

    default:
      return "Unsupported corpus body"
    }
    return nil
  }

  internal static func validateOperationRequest(_ body: [String: CBORValue]) -> String? {
    let allowed: Set<String> = [
      "operation_id", "profile", "action", "context", "payload", "expires_after_ms",
    ]
    guard Set(body.keys).isSubset(of: allowed) else { return "UnknownField" }
    guard let identifier = body["operation_id"] else {
      return "MissingField { field: \"operation_id\" }"
    }
    guard case .bytes(let bytes) = identifier, bytes.count == Constants.operationIDLength else {
      return "WrongType { field: \"operation_id\" }"
    }
    guard case .text? = body["profile"], case .text? = body["action"],
      case .map? = body["context"], case .map? = body["payload"]
    else { return "WrongType { field: \"body\" }" }
    if let lifetime = body["expires_after_ms"] {
      guard case .unsigned = lifetime else { return "WrongType { field: \"expires_after_ms\" }" }
    }
    return nil
  }

  private static func validateSessionReady(_ body: [String: CBORValue]) -> String? {
    guard Set(body.keys).isSubset(of: ["parameters", "nonce", "display_name"]) else {
      return "UnknownField"
    }
    guard case .bytes(let nonce)? = body["nonce"], nonce.count == Constants.readyNonceLength
    else { return "WrongType { field: \"nonce\" }" }
    guard case .map? = body["parameters"], case .text? = body["display_name"] else {
      return "WrongType { field: \"body\" }"
    }
    return nil
  }
}
