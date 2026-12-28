// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reads an authenticated envelope as a typed message.
///
/// Only an authenticated envelope reaches this point, so a body that does not
/// parse here is an authenticated peer sending something the protocol
/// forbids.
internal enum SessionMessageCodec {
  /// The typed message an authenticated envelope carries.
  internal static func message(from envelope: Envelope, nowMilliseconds: UInt64) throws
    -> TypedMessage
  {
    switch envelope.messageType {
    case .operationRequest:
      do {
        return .operationRequest(
          try OperationRequest.from(
            wireBody: envelope.body, localStartMilliseconds: nowMilliseconds))
      } catch let refusal as OperationRequestRefusal {
        return .operationRequestRefused(refusal)
      }

    case .travelChunk:
      return .travelChunk(try TravelChunk(body: envelope.body))

    case .operationProgress:
      if case .text("travel_read") = envelope.body["event"] {
        return try RappTravelProgress.decode(envelope.body)
      }
      return .operationProgress(try OperationProgressMessage.from(wireBody: envelope.body))

    case .operationResult:
      return .operationResult(try OperationResultMessage.from(wireBody: envelope.body))

    case .error:
      return .error(try ProtocolErrorMessage.from(wireBody: envelope.body))

    case .cardStatus:
      return .cardStatus(try RappCardStatus.from(wireBody: envelope.body))

    default:
      return .other(envelope.messageType)
    }
  }
}
