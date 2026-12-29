// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RappEngine

@Suite("RAPP travel document disclosure")
internal struct TravelCorpusTests {
  private struct Corpus: Decodable {
    let sessionId: String
    let request: String
    let cases: [Scenario]

  }

  private struct Scenario: Decodable {
    let name: String
    let request: String?
    let frames: [String]
    let outcome: String
  }

  private static func refusal(_ request: OperationRequest, after response: RequesterDispatch)
    throws -> String
  {
    guard case .readTravel(let scan) = request.operation,
      case .cardStatus(let status) = response
    else { throw EngineError.invalidLocalValue }
    switch scan.unavailable(on: status) {
    case .cardError:
      return "card_error"
    case .requestInvalidOrUnsupported:
      return "unsupported"
    default:
      throw EngineError.invalidLocalValue
    }
  }

  private static func replay(_ scenario: Scenario, _ request: OperationRequest, session: Data)
    throws -> String
  {
    var engine = RequesterOperationEngine()
    var sequence = SequenceGuard(sessionIdentifier: session)
    for (index, hex) in scenario.frames.enumerated() {
      let envelope = try Envelope.decode(Data(hex: hex))
      try sequence.acceptIncoming(
        sessionIdentifier: envelope.sessionIdentifier, sequence: envelope.sequence)
      if index == 0 {
        #expect(envelope.messageType == .sessionReady)
        continue
      }
      let message = try SessionMessageCodec.message(from: envelope, nowMilliseconds: 0)
      #expect(message.wireBody() == envelope.body, "\(scenario.name)")
      let response = try engine.receive(message)
      switch response {
      case .travelInterrupted:
        #expect(engine.sessionClosed() == request.operationIdentifier)
        return "interrupted"
      case .travelCompleted(_, let value):
        #expect((value.portrait != nil) == (scenario.name != "text-only"))
        #expect((value.signature != nil) == ["both-images", "all-fields"].contains(scenario.name))
        if ["all-fields", "text-only"].contains(scenario.name) {
          #expect(value.details.count == RappTravelDetail.allCases.count)
        }
        return "completed"
      case .ended(_, let status, _):
        return status.rawValue
      default:
        break
      }
      if index == 1 {
        do {
          let outbound = try engine.begin(request)
          #expect(outbound == .operationRequest(request))
        } catch EngineError.invalidLocalValue {
          return try refusal(request, after: response)
        }
      }
    }
    #expect(engine.sessionClosed() == request.operationIdentifier)
    return "disconnect"
  }
  @Test("The requester releases only a complete consented result")
  internal func vectors() throws {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let corpus = try decoder.decode(
      Corpus.self, from: CorpusFile.data(named: "rapp-travel-v26.12.29.json", filePath: #filePath))
    for scenario in corpus.cases {
      let outcome: String
      do {
        let envelope = try Envelope.decode(Data(hex: scenario.request ?? corpus.request))
        guard
          case .operationRequest(let request) = try SessionMessageCodec.message(
            from: envelope, nowMilliseconds: 0)
        else {
          Issue.record("Missing travel request")
          return
        }
        outcome = try Self.replay(scenario, request, session: Data(hex: corpus.sessionId))
      } catch {
        outcome = "violation"
      }
      #expect(outcome == scenario.outcome, "\(scenario.name)")
    }
  }

}
