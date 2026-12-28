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
    let frames: [String]
    let outcome: String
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
      let response = try engine.receive(message)
      switch response {
      case .travelCompleted(_, let value):
        #expect(value.portrait != nil)
        #expect((value.signature != nil) == (scenario.name == "both-images"))
        return "completed"
      case .ended(_, let status, _):
        return status.rawValue
      default:
        break
      }
      if index == 1 {
        do { _ = try engine.begin(request) } catch EngineError.invalidLocalValue {
          return "unsupported"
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
      Corpus.self, from: CorpusFile.data(named: "rapp-travel-v26.12.28.json", filePath: #filePath))
    let envelope = try Envelope.decode(Data(hex: corpus.request))
    guard
      case .operationRequest(let request) = try SessionMessageCodec.message(
        from: envelope, nowMilliseconds: 0)
    else {
      Issue.record("Missing travel request")
      return
    }
    for scenario in corpus.cases {
      let outcome: String
      do {
        outcome = try Self.replay(scenario, request, session: Data(hex: corpus.sessionId))
      } catch {
        outcome = "violation"
      }
      #expect(outcome == scenario.outcome, "\(scenario.name)")
    }
  }

}
